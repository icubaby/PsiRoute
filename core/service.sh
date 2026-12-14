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

    echo -e "  ${C4}╭────┬──────┬─────────────────┬───────┬───────┬──────────────┬─────────┬─────────────────╮${NC}"
    printf "  ${C4}│${NC} ${BOLD}${C1}%-2s${NC} ${C4}│${NC} ${BOLD}${C1}%-4s${NC} ${C4}│${NC} ${BOLD}${C1}%-15s${NC} ${C4}│${NC} ${BOLD}${C1}%-5s${NC} ${C4}│${NC} ${BOLD}${C1}%-5s${NC} ${C4}│${NC} ${BOLD}${C1}%-12s${NC} ${C4}│${NC} ${BOLD}${C1}%-7s${NC} ${C4}│${NC} ${BOLD}${C1}%-15s${NC} ${C4}│${NC}\n" \
        "ID" "CODE" "COUNTRY" "STATE" "PORT" "CPU / RAM" "UPTIME" "EXIT IP"
    echo -e "  ${C4}├────┼──────┼─────────────────┼───────┼───────┼──────────────┼─────────┼─────────────────┤${NC}"

    local active_count=0
    local total_count=0
    while IFS='|' read -r id code name port; do
        [[ -z "${id}" ]] && continue
        ((total_count++))

        if [[ "${running_ids}" == *" ${id} "* ]]; then
            ((active_count++))

            local cpu_ram="0.0% / 0.0M"
            local pid
            pid=$(get_node_pid "${id}" 2>/dev/null || true)
            if [[ -n "${pid}" ]]; then
                cpu_ram=$(ps -p "${pid}" -o %cpu=,rss= 2>/dev/null | \
                    awk '{c+=$1; r+=$2} END {if (NR>0) printf "%.1f%% / %.1fM", c, r/1024; else print "0.0% / 0.0M"}')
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

            local exit_ip="" ip_color="${C6}" ip_text=""
            [[ -f "${tmp_ip_dir}/ip_${id}" ]] && exit_ip=$(cat "${tmp_ip_dir}/ip_${id}")
            if [[ -z "${exit_ip}" ]]; then
                ip_color="${YELLOW}"
                ip_text="connecting..."
            else
                ip_text="${exit_ip}"
            fi

            printf "  ${C4}│${NC} ${C6}%-2s${NC} ${C4}│${NC} ${C1}%-4s${NC} ${C4}│${NC} ${C6}%-15s${NC} ${C4}│${NC} ${BGREEN}%-5s${NC} ${C4}│${NC} ${C6}%-5s${NC} ${C4}│${NC} ${TEAL}%-12s${NC} ${C4}│${NC} ${C6}%-7s${NC} ${C4}│${NC} ${ip_color}%-15s${NC} ${C4}│${NC}\n" \
                "${id}" "${code}" "${name:0:15}" "ON" "${port}" "${cpu_ram:0:12}" "${uptime_str:0:7}" "${ip_text:0:15}"
        else
            printf "  ${C4}│${NC} ${GRAY}%-2s${NC} ${C4}│${NC} ${GRAY}%-4s${NC} ${C4}│${NC} ${GRAY}%-15s${NC} ${C4}│${NC} ${GRAY}%-5s${NC} ${C4}│${NC} ${GRAY}%-5s${NC} ${C4}│${NC} ${GRAY}%-12s${NC} ${C4}│${NC} ${GRAY}%-7s${NC} ${C4}│${NC} ${GRAY}%-15s${NC} ${C4}│${NC}\n" \
                "${id}" "${code}" "${name:0:15}" "OFF" "${port}" "-" "-" "-"
        fi
    done < "${PSIROUTE_LOCATIONS_DB}"

    rm -rf "${tmp_ip_dir}"
    local wd_text="OFF" wd_color="${BRED}"
    if systemctl is-active --quiet psiroute-watchdog.timer 2>/dev/null; then
        wd_text="ON"
        wd_color="${BGREEN}"
    fi
    local nodes_summary="${active_count}/${total_count}"
    echo -e "  ${C4}├────┴──────┴─────────────────┴───────┴───────┴──────────────┴─────────┴─────────────────┤${NC}"
    printf "  ${C4}│${NC}  ${C1}Active Nodes:${NC} ${C6}%-10s${NC} ${C4}│${NC}  ${C1}Auto-Reconnect:${NC} ${wd_color}%-6s${NC}                                    ${C4}│${NC}\n" \
        "${nodes_summary}" "${wd_text}"
    echo -e "  ${C4}╰────────────────────────────────────────────────────────────────────────────────────────╯${NC}"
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
    if [[ -z "${running_ids// /}" ]]; then
        log_warn "No active locations are currently running."
        return 0
    fi

    echo -e "  ${C4}╭─────┬───────┬─────────────────────┬───────────────────┬──────────────╮${NC}"
    printf "  ${C4}│${NC} ${BOLD}${C1}%-3s${NC} ${C4}│${NC} ${BOLD}${C1}%-5s${NC} ${C4}│${NC} ${BOLD}${C1}%-19s${NC} ${C4}│${NC} ${BOLD}${C1}%-17s${NC} ${C4}│${NC} ${BOLD}${C1}%-12s${NC} ${C4}│${NC}\n" \
        "ID" "CODE" "COUNTRY" "ENDPOINT" "STATUS"
    echo -e "  ${C4}├─────┼───────┼─────────────────────┼───────────────────┼──────────────┤${NC}"

    while IFS='|' read -r id code name port; do
        [[ -z "${id}" ]] && continue
        if [[ "${running_ids}" == *" ${id} "* ]]; then
            printf "  ${C4}│${NC} ${C6}%-3s${NC} ${C4}│${NC} ${C1}%-5s${NC} ${C4}│${NC} ${C6}%-19s${NC} ${C4}│${NC} ${C6}%-17s${NC} ${C4}│${NC} ${BGREEN}%-12s${NC} ${C4}│${NC}\n" \
                "${id}" "${code}" "${name:0:19}" "127.0.0.1:${port}" "RUNNING"
        fi
    done < "${PSIROUTE_LOCATIONS_DB}"
    echo -e "  ${C4}╰─────┴───────┴─────────────────────┴───────────────────┴──────────────╯${NC}"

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

write_probe_config() {
    local cfg_path="$1"
    local code="$2"
    local s_port="$3"
    local h_port="$4"
    cat > "${cfg_path}" <<EOF
{
  "PropagationChannelId": "FFFFFFFFFFFFFFFF",
  "SponsorId": "FFFFFFFFFFFFFFFF",
  "RemoteServerListUrl": "https://s3.amazonaws.com//psiphon/web/mjr4-p23r-puwl/server_list_compressed",
  "RemoteServerListSignaturePublicKey": "MIICIDANBgkqhkiG9w0BAQEFAAOCAg0AMIICCAKCAgEAt7Ls+/39r+T6zNW7GiVpJfzq/xvL9SBH5rIFnk0RXYEYavax3WS6HOD35eTAqn8AniOwiH+DOkvgSKF2caqk/y1dfq47Pdymtwzp9ikpB1C5OfAysXzBiwVJlCdajBKvBZDerV1cMvRzCKvKwRmvDmHgphQQ7WfXIGbRbmmk6opMBh3roE42KcotLFtqp0RRwLtcBRNtCdsrVsjiI1Lqz/lH+T61sGjSjQ3CHMuZYSQJZo/KrvzgQXpkaCTdbObxHqb6/+i1qaVOfEsvjoiyzTxJADvSytVtcTjijhPEV6XskJVHE1Zgl+7rATr/pDQkw6DPCNBS1+Y6fy7GstZALQXwEDN/qhQI9kWkHijT8ns+i1vGg00Mk/6J75arLhqcodWsdeG/M/moWgqQAnlZAGVtJI1OgeF5fsPpXu4kctOfuZlGjVZXQNW34aOzm8r8S0eVZitPlbhcPiR4gT/aSMz/wd8lZlzZYsje/Jr8u/YtlwjjreZrGRmG8KMOzukV3lLmMppXFMvl4bxv6YFEmIuTsOhbLTwFgh7KYNjodLj/LsqRVfwz31PgWQFTEPICV7GCvgVlPRxnofqKSjgTWI4mxDhBpVcATvaoBl1L/6WLbFvBsoAUBItWwctO2xalKxF5szhGm8lccoc5MZr8kfE0uxMgsxz4er68iCID+rsCAQM=",
  "RemoteServerListDownloadFilename": "remote_server_list",
  "EgressRegion": "${code}",
  "LocalSocksProxyPort": ${s_port},
  "LocalHttpProxyPort": ${h_port},
  "UseIndistinguishableTLS": true
}
EOF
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

    log_info "Inspecting active server for #${id} (${name})..."
    local cur_ip cur_ping cur_geo
    cur_ip=$(fetch_exit_ip "${port}" 4 || true)
    if [[ -n "${cur_ip}" ]]; then
        cur_ping=$(measure_ping_ms "${port}")
        cur_geo=$(fetch_geo_info "${cur_ip}" 25)
    else
        cur_ip="connecting..."
        cur_ping="-"
        cur_geo="-"
    fi

    local probe_dir probe_pid=""
    probe_dir=$(mktemp -d "${PSIROUTE_STATE_DIR}/probe.XXXXXX")
    cleanup_probe() {
        if [[ -n "${probe_pid}" ]] && kill -0 "${probe_pid}" 2>/dev/null; then
            kill "${probe_pid}" 2>/dev/null || true
            sleep 0.2
            kill -9 "${probe_pid}" 2>/dev/null || true
            wait "${probe_pid}" 2>/dev/null || true
        fi
        probe_pid=""
        rm -rf "${probe_dir}"
    }
    trap 'cleanup_probe; trap - INT TERM; return 130' INT TERM

    local seen_ips=" ${cur_ip} "
    local live_data_dir="${PSIROUTE_STATE_DIR}/data_${id}"
    local cached_list=""
    cached_list=$(find "${live_data_dir}" -type f -name 'remote_server_list' 2>/dev/null | head -n 1 || true)

    while true; do
        local attempt=0 cand_ip="" cand_ping="-" cand_geo="-"
        local probe_socks probe_http
        probe_socks=$(find_free_probe_port)
        probe_http=$((probe_socks + 200))

        while (( attempt < 3 )); do
            ((attempt++))
            if (( attempt == 1 )); then
                log_info "Probing alternative server for ${name} (${code}) without disconnecting live node..."
            else
                log_info "Duplicate IP hit, probing another server (${attempt}/3)..."
            fi

            rm -rf "${probe_dir}/data" "${probe_dir}/probe.log" "${probe_dir}/config.json"
            mkdir -p "${probe_dir}/data"
            [[ -n "${cached_list}" && -f "${cached_list}" ]] && cp -f "${cached_list}" "${probe_dir}/data/remote_server_list" 2>/dev/null || true
            write_probe_config "${probe_dir}/config.json" "${code}" "${probe_socks}" "${probe_http}"

            "${PSIROUTE_BIN}" -config "${probe_dir}/config.json" -dataRootDirectory "${probe_dir}/data" > "${probe_dir}/probe.log" 2>&1 &
            probe_pid=$!

            local waited=0
            cand_ip=""
            while (( waited < 22 )); do
                sleep 2
                waited=$((waited + 2))
                kill -0 "${probe_pid}" 2>/dev/null || break
                if grep -q '"count":1.*"noticeType":"Tunnels"' "${probe_dir}/probe.log" 2>/dev/null || (( waited >= 10 )); then
                    cand_ip=$(fetch_exit_ip "${probe_socks}" 3 || true)
                    [[ -n "${cand_ip}" ]] && break
                fi
            done

            if [[ -n "${cand_ip}" ]]; then
                cand_ping=$(measure_ping_ms "${probe_socks}")
                cand_geo=$(fetch_geo_info "${cand_ip}" 25)
            fi

            if [[ -n "${probe_pid}" ]] && kill -0 "${probe_pid}" 2>/dev/null; then
                kill "${probe_pid}" 2>/dev/null || true
                sleep 0.4
                kill -9 "${probe_pid}" 2>/dev/null || true
                wait "${probe_pid}" 2>/dev/null || true
            fi
            probe_pid=""

            if [[ -n "${cand_ip}" && "${seen_ips}" != *" ${cand_ip} "* ]]; then
                seen_ips+="${cand_ip} "
                break
            fi
        done

        if [[ -z "${cand_ip}" ]]; then
            log_warn "Could not reach an alternative server right now. Current IP remains active."
            echo ""
            read -rp "$(echo -e "  ${C1}>${NC} ${C6}Try probing again? [y/N]:${NC} ")" retry_ans
            if [[ "${retry_ans,,}" == "y" || "${retry_ans,,}" == "yes" ]]; then
                echo ""
                continue
            fi
            cleanup_probe
            trap - INT TERM
            log_ok "Kept current IP for ${name} (${code}): ${cur_ip} (zero downtime)."
            return 0
        fi

        local title_line="${name} (${code})  |  Port ${port}  |  Live Node Active"
        local cand_ping_color="${TEAL}"
        local cur_num="${cur_ping%ms}"
        local cand_num="${cand_ping%ms}"
        if [[ "${cur_num}" =~ ^[0-9]+$ && "${cand_num}" =~ ^[0-9]+$ ]]; then
            if (( cand_num < cur_num )); then
                cand_ping_color="${BGREEN}"
            elif (( cand_num > cur_num + 50 )); then
                cand_ping_color="${AMBER}"
            fi
        fi

        echo ""
        echo -e "  ${C4}╭──────────────────────────────────────────────────────────────────────╮${NC}"
        printf "  ${C4}│${NC}  ${BOLD}${C6}%-66s${NC}  ${C4}│${NC}\n" "${title_line}"
        echo -e "  ${C4}├────────────┬──────────────────┬─────────┬────────────────────────────┤${NC}"
        printf "  ${C4}│${NC}  ${BOLD}${C1}%-9s${NC} ${C4}│${NC}  ${BOLD}${C1}%-15s${NC} ${C4}│${NC}  ${BOLD}${C1}%-6s${NC} ${C4}│${NC}  ${BOLD}${C1}%-25s${NC} ${C4}│${NC}\n" \
            "SERVER" "IP ADDRESS" "PING" "CITY / DATACENTER"
        echo -e "  ${C4}├────────────┼──────────────────┼─────────┼────────────────────────────┤${NC}"
        printf "  ${C4}│${NC}  ${GRAY}%-9s${NC} ${C4}│${NC}  ${C6}%-15s${NC} ${C4}│${NC}  ${GRAY}%-6s${NC} ${C4}│${NC}  ${GRAY}%-25s${NC} ${C4}│${NC}\n" \
            "CURRENT" "${cur_ip}" "${cur_ping}" "${cur_geo}"
        printf "  ${C4}│${NC}  ${BGREEN}%-9s${NC} ${C4}│${NC}  ${WHITE}%-15s${NC} ${C4}│${NC}  ${cand_ping_color}%-6s${NC} ${C4}│${NC}  ${C6}%-25s${NC} ${C4}│${NC}\n" \
            "NEW IP" "${cand_ip}" "${cand_ping}" "${cand_geo}"
        echo -e "  ${C4}╰────────────┴──────────────────┴─────────┴────────────────────────────╯${NC}"
        echo ""

        read -rp "$(echo -e "  ${C1}>${NC} ${C6}Switch to NEW IP?${NC}  ${BGREEN}[y]${NC} ${C6}Apply${NC}  ${C4}│${NC}  ${AMBER}[n]${NC} ${C6}Next IP${NC}  ${C4}│${NC}  ${GRAY}[q] Cancel:${NC} ")" ans
        case "${ans,,}" in
            y|yes)
                echo ""
                log_info "Applying ${cand_ip} (${cand_geo}) to #${id} (${name})..."
                systemctl --no-ask-password stop "psiroute@${id}.service" 2>/dev/null || true
                rm -rf "${live_data_dir}"
                mv -f "${probe_dir}/data" "${live_data_dir}"
                systemctl --no-ask-password start "psiroute@${id}.service"

                local log_file="${PSIROUTE_LOG_DIR}/loc_${id}.log"
                local sw_wait=0 final_ip=""
                while (( sw_wait < 20 )); do
                    sleep 2
                    sw_wait=$((sw_wait + 2))
                    if grep -q '"count":1.*"noticeType":"Tunnels"' "${log_file}" 2>/dev/null || (( sw_wait >= 8 )); then
                        final_ip=$(fetch_exit_ip "${port}" 3 || true)
                        [[ -n "${final_ip}" ]] && break
                    fi
                done

                cleanup_probe
                trap - INT TERM

                if [[ -n "${final_ip}" ]]; then
                    local final_ping final_geo
                    final_ping=$(measure_ping_ms "${port}")
                    final_geo=$(fetch_geo_info "${final_ip}" 32)
                    log_ok "Active IP switched -> ${final_ip}  |  Ping: ${final_ping}  |  ${final_geo}"
                else
                    log_ok "Switched ${name} (${code}) to new server profile (bootstrapping...)."
                fi
                return 0
                ;;
            n|no)
                echo ""
                continue
                ;;
            *)
                cleanup_probe
                trap - INT TERM
                echo ""
                log_ok "Kept current IP for ${name} (${code}): ${cur_ip}  |  Ping: ${cur_ping}  |  ${cur_geo}"
                return 0
                ;;
        esac
    done
}

rotate_ip_prompt() {
    print_banner
    print_section_header "Change IP (Rotate)"

    local running_ids
    running_ids=" $(get_running_node_ids) "
    if [[ -z "${running_ids// /}" ]]; then
        log_warn "No active locations are currently running."
        return 0
    fi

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

    echo -e "  ${C4}╭─────┬───────┬──────────────────────┬─────────┬───────────────────────╮${NC}"
    printf "  ${C4}│${NC} ${BOLD}${C1}%-3s${NC} ${C4}│${NC} ${BOLD}${C1}%-5s${NC} ${C4}│${NC} ${BOLD}${C1}%-20s${NC} ${C4}│${NC} ${BOLD}${C1}%-7s${NC} ${C4}│${NC} ${BOLD}${C1}%-21s${NC} ${C4}│${NC}\n" \
        "ID" "CODE" "COUNTRY" "PORT" "CURRENT IP"
    echo -e "  ${C4}├─────┼───────┼──────────────────────┼─────────┼───────────────────────┤${NC}"

    while IFS='|' read -r id code name port; do
        [[ -z "${id}" ]] && continue
        if [[ "${running_ids}" == *" ${id} "* ]]; then
            local cur_ip="connecting..." ip_color="${C6}"
            [[ -f "${tmp_ip_dir}/ip_${id}" ]] && cur_ip=$(cat "${tmp_ip_dir}/ip_${id}")
            [[ "${cur_ip}" == "connecting..." ]] && ip_color="${YELLOW}"
            printf "  ${C4}│${NC} ${C6}%-3s${NC} ${C4}│${NC} ${C1}%-5s${NC} ${C4}│${NC} ${C6}%-20s${NC} ${C4}│${NC} ${C6}%-7s${NC} ${C4}│${NC} ${ip_color}%-21s${NC} ${C4}│${NC}\n" \
                "${id}" "${code}" "${name:0:20}" "${port}" "${cur_ip:0:21}"
        fi
    done < "${PSIROUTE_LOCATIONS_DB}"
    rm -rf "${tmp_ip_dir}"
    echo -e "  ${C4}╰─────┴───────┴──────────────────────┴─────────┴───────────────────────╯${NC}"

    echo ""
    read -rp "$(echo -e "  ${C1}>${NC} ${C6}Enter Location ID to change IP:${NC} ")" id
    [[ -z "${id}" ]] && return 0
    echo ""
    rotate_location_ip "${id}"
}
