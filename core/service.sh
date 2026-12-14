#!/usr/bin/env bash

install_systemd_template() {
    cat > /etc/systemd/system/psiroute@.service <<EOF
[Unit]
Description=PsiRoute Psiphon SOCKS5 Node #%i
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${PSIROUTE_DIR}/core/runner.sh start %i
ExecStopPost=/bin/rm -f ${PSIROUTE_STATE_DIR}/pid_%i.pid
Restart=always
RestartSec=6
Nice=10
IOSchedulingClass=best-effort
IOSchedulingPriority=7
LimitNOFILE=65535
OOMScoreAdjust=100

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
}

start_location() {
    local id="$1"
    local reload_flag="${2:-reload}"
    local loc_line
    loc_line=$(get_location_by_id "${id}")
    if [[ -z "${loc_line}" ]]; then
        log_err "Location ID #${id} does not exist."
        return 1
    fi
    IFS='|' read -r _ code name port <<< "${loc_line}"

    if systemctl is-active --quiet "psiroute@${id}.service" 2>/dev/null; then
        log_warn "Location #${id} (${code}) is already running on 127.0.0.1:${port}."
        return 0
    fi

    [[ ! -f /etc/systemd/system/psiroute@.service ]] && install_systemd_template
    ensure_watchdog_running

    systemctl --no-ask-password enable "psiroute@${id}.service" >/dev/null 2>&1
    systemctl --no-ask-password start "psiroute@${id}.service"

    log_info "Connecting #${id} (${name})..."
    local log_file="${PSIROUTE_LOG_DIR}/loc_${id}.log"
    local waited=0
    local exit_ip=""
    while (( waited < 24 )); do
        sleep 2
        waited=$((waited + 2))
        if ! systemctl is-active --quiet "psiroute@${id}.service" 2>/dev/null; then
            log_err "Node #${id} (${code}) failed to start. Recent log:"
            tail -n 15 "${log_file}" 2>/dev/null || true
            return 1
        fi
        if grep -q '"count":1.*"noticeType":"Tunnels"' "${log_file}" 2>/dev/null; then
            exit_ip=$(fetch_exit_ip "${port}" 3 || true)
            [[ -n "${exit_ip}" ]] && break
        elif (( waited >= 10 )); then
            exit_ip=$(fetch_exit_ip "${port}" 2 || true)
            [[ -n "${exit_ip}" ]] && break
        fi
    done

    if [[ -n "${exit_ip}" ]]; then
        log_ok "Connected #${id} (${name})  |  socks5://127.0.0.1:${port}  |  IP: ${exit_ip}"
    else
        log_ok "Started #${id} (${name})  |  socks5://127.0.0.1:${port}  |  Bootstrapping tunnel..."
    fi
    panel_sync_upsert "${code}" "${port}" "${reload_flag}"
}

stop_location() {
    local id="$1"
    local reload_flag="${2:-reload}"
    local code
    code=$(get_location_field "${id}" 2)
    [[ -z "${code}" ]] && { log_err "Location ID #${id} not found."; return 1; }

    systemctl --no-ask-password stop "psiroute@${id}.service" 2>/dev/null || true
    systemctl --no-ask-password disable "psiroute@${id}.service" >/dev/null 2>&1 || true
    log_ok "Stopped #${id} (${code})."
    panel_sync_remove "${code}" "${reload_flag}"
}

stop_all_locations() {
    local running_ids
    running_ids=$(get_running_node_ids)
    if [[ -z "${running_ids// /}" ]]; then
        log_warn "No active locations are running."
        return 0
    fi
    log_info "Stopping all active PsiRoute locations..."
    for id in ${running_ids}; do
        systemctl --no-ask-password stop "psiroute@${id}.service" 2>/dev/null || true
        systemctl --no-ask-password disable "psiroute@${id}.service" >/dev/null 2>&1 || true
    done
    panel_sync_remove_all
    log_ok "All locations stopped."
}

auto_best_connect() {
    print_banner
    print_section_header "Auto-Best Quick Connect"

    read -rp "$(echo -e "  ${C1}>${NC} ${C6}How many locations do you want to start? (1-5, default: 2):${NC} ")" count
    count="${count:-2}"
    if ! [[ "${count}" =~ ^[0-9]+$ ]] || (( count < 1 || count > 5 )); then
        log_err "Please enter a number between 1 and 5."
        return 1
    fi

    local candidates=(1 2 3 4 5 7 8 12)
    local started=0
    echo ""
    for id in "${candidates[@]}"; do
        (( started >= count )) && break
        if systemctl is-active --quiet "psiroute@${id}.service" 2>/dev/null; then
            continue
        fi
        if start_location "${id}" "no-reload"; then
            ((started++))
        fi
    done

    if (( started > 0 )); then
        panel_sync_reload_all
        echo ""
        log_ok "Connected ${started} top Psiphon location(s) successfully."
    else
        echo ""
        log_err "Could not connect new locations. Check Status Dashboard."
    fi
}

show_dashboard() {
    print_banner
    print_section_header "Live Status Dashboard"

    local running_ids
    running_ids=" $(get_running_node_ids) "

    local tmp_ip_dir
    tmp_ip_dir=$(mktemp -d)
    while IFS='|' read -r id _ _ port; do
        [[ -z "${id}" ]] && continue
        if [[ "${running_ids}" == *" ${id} "* ]]; then
            (
                local ip
                ip=$(fetch_exit_ip "${port}" 3 || true)
                echo "${ip}" > "${tmp_ip_dir}/ip_${id}"
            ) &
        fi
    done < "${PSIROUTE_LOCATIONS_DB}"
    wait

    printf "  ${BOLD}${C1}%-3s %-5s %-18s %-6s %-7s %-12s %-10s %-16s${NC}\n" \
        "ID" "CODE" "COUNTRY" "STATE" "PORT" "CPU / RAM" "UPTIME" "EXIT IP"
    echo -e "  ${C4}------------------------------------------------------------------------------------${NC}"

    local active_count=0
    local total_count=0
    while IFS='|' read -r id code name port; do
        [[ -z "${id}" ]] && continue
        ((total_count++))

        if [[ "${running_ids}" == *" ${id} "* ]]; then
            ((active_count++))

            local cpu_ram="0.0%/0M"
            local pid
            pid=$(get_node_pid "${id}" 2>/dev/null || true)
            if [[ -n "${pid}" ]]; then
                cpu_ram=$(ps -p "${pid}" -o %cpu=,rss= 2>/dev/null | \
                    awk '{c+=$1; r+=$2} END {if (NR>0) printf "%.1f%%/%.1fM", c, r/1024; else print "0.0%/0M"}')
            fi

            local active_ts
            active_ts=$(systemctl show -p ActiveEnterTimestampMonotonic --value "psiroute@${id}.service" 2>/dev/null || echo 0)
            local uptime_str="0s"
            if [[ -n "${active_ts}" && "${active_ts}" -gt 0 ]]; then
                local now_us
                now_us=$(awk '{printf "%.0f", $1*1000000}' /proc/uptime)
                local diff_s=$(( (now_us - active_ts) / 1000000 ))
                (( diff_s < 0 )) && diff_s=0
                if (( diff_s >= 3600 )); then
                    uptime_str="$((diff_s/3600))h$(((diff_s%3600)/60))m"
                elif (( diff_s >= 60 )); then
                    uptime_str="$((diff_s/60))m$((diff_s%60))s"
                else
                    uptime_str="${diff_s}s"
                fi
            fi

            local exit_ip=""
            [[ -f "${tmp_ip_dir}/ip_${id}" ]] && exit_ip=$(cat "${tmp_ip_dir}/ip_${id}")
            if [[ -z "${exit_ip}" ]]; then
                exit_ip="${YELLOW}connecting...${NC}"
            else
                exit_ip="${C6}${exit_ip}${NC}"
            fi

            printf "  ${C6}%-3s${NC} ${C1}%-5s${NC} %-18s ${BGREEN}%-6s${NC} ${C6}%-7s${NC} %-12s %-10s %-20b\n" \
                "${id}" "${code}" "${name}" "ON" "${port}" "${cpu_ram}" "${uptime_str}" "${exit_ip}"
        else
            printf "  ${GRAY}%-3s %-5s %-18s %-6s %-7s %-12s %-10s %-16s${NC}\n" \
                "${id}" "${code}" "${name}" "OFF" "${port}" "-" "-" "-"
        fi
    done < "${PSIROUTE_LOCATIONS_DB}"

    rm -rf "${tmp_ip_dir}"
    local wd_text="${BRED}OFF${NC}"
    systemctl is-active --quiet psiroute-watchdog.timer 2>/dev/null && wd_text="${BGREEN}ON${NC}"
    echo -e "  ${C4}------------------------------------------------------------------------------------${NC}"
    echo -e "  ${C1}Active Nodes:${NC} ${C6}${active_count}/${total_count}${NC}   ${C4}|${NC}   ${C1}Auto-Reconnect:${NC} ${wd_text}"
}

start_locations_prompt() {
    print_banner
    print_section_header "Start Location(s)"
    list_locations_compact
    echo ""
    read -rp "$(echo -e "  ${C1}>${NC} ${C6}Enter Location ID(s)${NC} ${GRAY}(e.g. 1 or 1,2,5 or 1.4.8)${NC}: ")" input
    [[ -z "${input}" ]] && return 0
    echo ""
    local ids
    ids=($(parse_id_list "${input}"))
    if (( ${#ids[@]} == 0 )); then
        log_warn "No valid Location IDs entered."
        return 0
    fi
    local started=0
    for id in "${ids[@]}"; do
        if start_location "${id}" "no-reload"; then
            ((started++))
        fi
    done
    (( started > 0 )) && panel_sync_reload_all
}

stop_locations_prompt() {
    print_banner
    print_section_header "Stop Active Location(s)"

    local running_ids
    running_ids=" $(get_running_node_ids) "
    local count=0

    printf "  ${BOLD}${C1}%-4s %-6s %-22s %-8s %-10s${NC}\n" \
        "ID" "CODE" "COUNTRY" "PORT" "STATUS"
    echo -e "  ${C4}--------------------------------------------------------${NC}"

    while IFS='|' read -r id code name port; do
        [[ -z "${id}" ]] && continue
        if [[ "${running_ids}" == *" ${id} "* ]]; then
            printf "  ${C6}%-4s${NC} ${C1}%-6s${NC} %-22s ${C6}%-8s${NC} ${BGREEN}%-10s${NC}\n" \
                "${id}" "${code}" "${name}" "${port}" "RUNNING"
            ((count++))
        fi
    done < "${PSIROUTE_LOCATIONS_DB}"

    if (( count == 0 )); then
        echo -e "  ${GRAY}No active locations are currently running.${NC}"
        return 0
    fi

    echo ""
    read -rp "$(echo -e "  ${C1}>${NC} ${C6}Enter Location ID(s) or type ${C1}all${NC} ${C6}to stop all${NC}: ")" input
    [[ -z "${input}" ]] && return 0
    echo ""
    if [[ "${input,,}" == "all" ]]; then
        stop_all_locations
        return 0
    fi
    local ids
    ids=($(parse_id_list "${input}"))
    if (( ${#ids[@]} == 0 )); then
        log_warn "No valid Location IDs entered."
        return 0
    fi
    local stopped=0
    for id in "${ids[@]}"; do
        if stop_location "${id}" "no-reload"; then
            ((stopped++))
        fi
    done
    (( stopped > 0 )) && panel_sync_reload_all
}

change_port_prompt() {
    print_banner
    print_section_header "Change Location SOCKS5 Port"
    list_locations_compact
    echo ""
    read -rp "$(echo -e "  ${C1}>${NC} ${C6}Location ID:${NC} ")" id
    [[ -z "$(get_location_by_id "${id}")" ]] && { log_err "Invalid ID."; return 1; }
    read -rp "$(echo -e "  ${C1}>${NC} ${C6}New Port [${PORT_MIN}-${PORT_MAX}]:${NC} ")" new_port
    validate_port "${new_port}" || return 1

    local code
    code=$(get_location_field "${id}" 2)
    update_location_field "${id}" 4 "${new_port}"
    if systemctl is-active --quiet "psiroute@${id}.service" 2>/dev/null; then
        systemctl --no-ask-password restart "psiroute@${id}.service"
        log_ok "Port updated to 127.0.0.1:${new_port} and service restarted."
        panel_sync_upsert "${code}" "${new_port}"
    else
        log_ok "Port updated to 127.0.0.1:${new_port}."
    fi
}

rotate_location_ip() {
    local id="$1"
    local loc_line
    loc_line=$(get_location_by_id "${id}")
    if [[ -z "${loc_line}" ]]; then
        log_err "Location ID #${id} not found."
        return 1
    fi
    IFS='|' read -r _ code name port <<< "${loc_line}"

    if ! systemctl is-active --quiet "psiroute@${id}.service" 2>/dev/null; then
        log_err "Location #${id} (${code}) is not running. Start it first."
        return 1
    fi

    local prev_ip=""
    prev_ip=$(fetch_exit_ip "${port}" 3 || true)

    while true; do
        local attempt=0 new_ip="" lat_ms="-"
        while (( attempt < 3 )); do
            ((attempt++))
            if (( attempt == 1 )); then
                log_info "Fetching a fresh IP for #${id} (${name})..."
            else
                log_info "Same IP returned (${prev_ip}), retrying for a different server (${attempt}/3)..."
            fi

            systemctl --no-ask-password stop "psiroute@${id}.service" 2>/dev/null || true
            if [[ -d "${PSIROUTE_STATE_DIR}/data_${id}" ]]; then
                find "${PSIROUTE_STATE_DIR}/data_${id}" -type f ! -name 'remote_server_list' -delete 2>/dev/null || true
            fi
            rm -rf "${PSIROUTE_STATE_DIR}/cache_${id}"
            systemctl --no-ask-password start "psiroute@${id}.service"

            local log_file="${PSIROUTE_LOG_DIR}/loc_${id}.log"
            local waited=0
            new_ip=""
            while (( waited < 24 )); do
                sleep 2
                waited=$((waited + 2))
                if grep -q '"count":1.*"noticeType":"Tunnels"' "${log_file}" 2>/dev/null || (( waited >= 10 )); then
                    new_ip=$(fetch_exit_ip "${port}" 3 || true)
                    if [[ -n "${new_ip}" ]]; then
                        break
                    fi
                fi
            done

            if [[ -n "${new_ip}" && ( -z "${prev_ip}" || "${new_ip}" != "${prev_ip}" ) ]]; then
                break
            fi
        done

        if [[ -n "${new_ip}" ]]; then
            local lat_s
            lat_s=$(curl -o /dev/null -s -w '%{time_starttransfer}' --max-time 3 --socks5-hostname "127.0.0.1:${port}" https://cp.cloudflare.com/generate_204 2>/dev/null || echo "0")
            lat_ms=$(awk -v t="${lat_s}" 'BEGIN {printf "%.0fms", t*1000}')
            if [[ -n "${prev_ip}" && "${new_ip}" != "${prev_ip}" ]]; then
                log_ok "Changed IP for ${name} (${code}): ${prev_ip} -> ${new_ip}  |  Ping: ${lat_ms}  |  Port: ${port}"
            else
                log_ok "Active IP for ${name} (${code}): ${new_ip}  |  Ping: ${lat_ms}  |  Port: ${port}"
            fi
            prev_ip="${new_ip}"
        else
            log_warn "Still connecting to ${name} (${code})... check Status Dashboard in a few seconds."
        fi

        if [[ "${2:-}" == "--once" ]]; then
            return 0
        fi

        echo ""
        read -rp "$(echo -e "  ${C1}>${NC} ${C6}Keep this IP? [Y/n]${NC} ${GRAY}(n = try another IP)${NC}: ")" ans
        if [[ "${ans,,}" == "n" || "${ans,,}" == "no" ]]; then
            echo ""
            continue
        fi
        log_ok "Locked on ${new_ip:-current IP} for ${name} (${code})."
        return 0
    done
}

rotate_ip_prompt() {
    print_banner
    print_section_header "Change IP (Rotate)"

    local running_ids
    running_ids=" $(get_running_node_ids) "
    local count=0

    local tmp_ip_dir
    tmp_ip_dir=$(mktemp -d)
    while IFS='|' read -r id _ _ port; do
        [[ -z "${id}" ]] && continue
        if [[ "${running_ids}" == *" ${id} "* ]]; then
            (
                local ip
                ip=$(fetch_exit_ip "${port}" 3 || echo "connecting...")
                echo "${ip:-connecting...}" > "${tmp_ip_dir}/ip_${id}"
            ) &
        fi
    done < "${PSIROUTE_LOCATIONS_DB}"
    wait

    printf "  ${BOLD}${C1}%-4s %-6s %-20s %-7s %-16s${NC}\n" \
        "ID" "CODE" "COUNTRY" "PORT" "CURRENT IP"
    echo -e "  ${C4}--------------------------------------------------------------${NC}"

    while IFS='|' read -r id code name port; do
        [[ -z "${id}" ]] && continue
        if [[ "${running_ids}" == *" ${id} "* ]]; then
            local cur_ip="connecting..."
            [[ -f "${tmp_ip_dir}/ip_${id}" ]] && cur_ip=$(cat "${tmp_ip_dir}/ip_${id}")
            printf "  ${C6}%-4s${NC} ${C1}%-6s${NC} %-20s ${C6}%-7s${NC} ${C6}%-16s${NC}\n" \
                "${id}" "${code}" "${name}" "${port}" "${cur_ip}"
            ((count++))
        fi
    done < "${PSIROUTE_LOCATIONS_DB}"
    rm -rf "${tmp_ip_dir}"

    if (( count == 0 )); then
        echo -e "  ${GRAY}No active locations are currently running.${NC}"
        return 0
    fi

    echo ""
    read -rp "$(echo -e "  ${C1}>${NC} ${C6}Enter Location ID to change IP:${NC} ")" id
    [[ -z "${id}" ]] && return 0
    echo ""
    rotate_location_ip "${id}"
}
