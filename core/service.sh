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

print_start_results_table() {
    local -n rows_ref=$1
    local connected_cnt="$2"

    echo ""
    echo -e "  ${C4}╭────┬──────┬────────────────┬─────────────────┬─────────────────┬────────────────╮${NC}"
    printf "  ${C4}│${NC} ${BOLD}${C1}%-2s${NC} ${C4}│${NC} ${BOLD}${C1}%-4s${NC} ${C4}│${NC} ${BOLD}${C1}%-14s${NC} ${C4}│${NC} ${BOLD}${C1}%-15s${NC} ${C4}│${NC} ${BOLD}${C1}%-15s${NC} ${C4}│${NC} ${BOLD}${C1}%-14s${NC} ${C4}│${NC}\n" \
        "ID" "CODE" "COUNTRY" "ENDPOINT" "EXIT IP" "PANEL SYNC"
    echo -e "  ${C4}├────┼──────┼────────────────┼─────────────────┼─────────────────┼────────────────┤${NC}"

    local row
    for row in "${rows_ref[@]}"; do
        local r_id r_code r_name r_port r_ip r_sync r_state
        IFS='|' read -r r_id r_code r_name r_port r_ip r_sync r_state <<< "${row}"
        local ip_col="${BGREEN}" sync_col="${TEAL}"
        case "${r_state}" in
            boot)    ip_col="${YELLOW}" ;;
            already) ip_col="${AMBER}" ;;
            fail)    ip_col="${BRED}" ;;
        esac
        [[ "${r_sync}" == "Standalone" || "${r_sync}" == "-" ]] && sync_col="${GRAY}"
        printf "  ${C4}│${NC} ${C6}%-2s${NC} ${C4}│${NC} ${C1}%-4s${NC} ${C4}│${NC} ${C6}%-14s${NC} ${C4}│${NC} ${C6}%-15s${NC} ${C4}│${NC} ${ip_col}%-15s${NC} ${C4}│${NC} ${sync_col}%-14s${NC} ${C4}│${NC}\n" \
            "${r_id:0:2}" "${r_code:0:4}" "${r_name:0:14}" "127.0.0.1:${r_port}" "${r_ip:0:15}" "${r_sync:0:14}"
    done

    local wd_text="OFF" wd_col="${BRED}"
    if systemctl is-active --quiet psiroute-watchdog.timer 2>/dev/null; then
        wd_text="ON"
        wd_col="${BGREEN}"
    fi
    local conn_str="${connected_cnt} node(s)"
    echo -e "  ${C4}├────┴──────┴────────────────┴─────────────────┴─────────────────┴────────────────┤${NC}"
    printf "  ${C4}│${NC}  ${C1}Connected:${NC} ${BGREEN}%-11s${NC} ${C4}│${NC}  ${C1}Outbound Tag:${NC} ${C6}%-15s${NC} ${C4}│${NC}  ${C1}Watchdog:${NC} ${wd_col}%-3s${NC}       ${C4}│${NC}\n" \
        "${conn_str}" "PsiRoute-<CODE>" "${wd_text}"
    echo -e "  ${C4}╰─────────────────────────────────────────────────────────────────────────────────╯${NC}"
}

print_stop_results_table() {
    local -n srows_ref=$1
    local stopped_cnt="$2"

    echo ""
    echo -e "  ${C4}╭────┬──────┬────────────────┬─────────────────┬─────────────────┬────────────────╮${NC}"
    printf "  ${C4}│${NC} ${BOLD}${C1}%-2s${NC} ${C4}│${NC} ${BOLD}${C1}%-4s${NC} ${C4}│${NC} ${BOLD}${C1}%-14s${NC} ${C4}│${NC} ${BOLD}${C1}%-15s${NC} ${C4}│${NC} ${BOLD}${C1}%-15s${NC} ${C4}│${NC} ${BOLD}${C1}%-14s${NC} ${C4}│${NC}\n" \
        "ID" "CODE" "COUNTRY" "ENDPOINT" "STATE" "PANEL SYNC"
    echo -e "  ${C4}├────┼──────┼────────────────┼─────────────────┼─────────────────┼────────────────┤${NC}"

    local row
    for row in "${srows_ref[@]}"; do
        local r_id r_code r_name r_port r_state r_sync
        IFS='|' read -r r_id r_code r_name r_port r_state r_sync <<< "${row}"
        local sync_col="${TEAL}"
        [[ "${r_sync}" == "Standalone" || "${r_sync}" == "-" ]] && sync_col="${GRAY}"
        printf "  ${C4}│${NC} ${C6}%-2s${NC} ${C4}│${NC} ${C1}%-4s${NC} ${C4}│${NC} ${C6}%-14s${NC} ${C4}│${NC} ${GRAY}%-15s${NC} ${C4}│${NC} ${BRED}%-15s${NC} ${C4}│${NC} ${sync_col}%-14s${NC} ${C4}│${NC}\n" \
            "${r_id:0:2}" "${r_code:0:4}" "${r_name:0:14}" "127.0.0.1:${r_port}" "${r_state:0:15}" "${r_sync:0:14}"
    done

    local stop_str="${stopped_cnt} node(s) stopped"
    echo -e "  ${C4}├────┴──────┴────────────────┴─────────────────┴─────────────────┴────────────────┤${NC}"
    printf "  ${C4}│${NC}  ${C1}Summary:${NC} ${C6}%-69s${NC} ${C4}│${NC}\n" "${stop_str}"
    echo -e "  ${C4}╰─────────────────────────────────────────────────────────────────────────────────╯${NC}"
}

LAST_START_ROW=""

start_location() {
    local id="$1"
    local reload_flag="${2:-reload}"
    local quiet_ui="${3:-verbose}"
    LAST_START_ROW=""

    local loc_line
    loc_line=$(get_location_by_id "${id}")
    if [[ -z "${loc_line}" ]]; then
        [[ "${quiet_ui}" != "quiet" ]] && log_err "Location ID #${id} does not exist."
        return 1
    fi
    IFS='|' read -r _ code name port <<< "${loc_line}"

    if systemctl is-active --quiet "psiroute@${id}.service" 2>/dev/null; then
        LAST_START_ROW="${id}|${code}|${name}|${port}|ALREADY ON|-|already"
        [[ "${quiet_ui}" != "quiet" ]] && log_warn "Location #${id} (${code}) is already running on 127.0.0.1:${port}."
        return 0
    fi

    [[ ! -f /etc/systemd/system/psiroute@.service ]] && install_systemd_template
    ensure_watchdog_running

    systemctl --no-ask-password enable "psiroute@${id}.service" >/dev/null 2>&1
    systemctl --no-ask-password start "psiroute@${id}.service"

    printf "  ${C1}[..]${NC} ${C6}Connecting #%-2s (%s) on 127.0.0.1:%s...${NC}\r" "${id}" "${name}" "${port}"
    local log_file="${PSIROUTE_LOG_DIR}/loc_${id}.log"
    local waited=0
    local exit_ip=""
    while (( waited < 24 )); do
        sleep 2
        waited=$((waited + 2))
        if ! systemctl is-active --quiet "psiroute@${id}.service" 2>/dev/null; then
            printf "\r\033[K"
            LAST_START_ROW="${id}|${code}|${name}|${port}|FAILED|-|fail"
            log_err "Node #${id} (${code}) failed to start. Recent log:"
            tail -n 10 "${log_file}" 2>/dev/null || true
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
    printf "\r\033[K"

    panel_sync_upsert "${code}" "${port}" "${reload_flag}" "quiet"
    local sync_cell="${LAST_PANEL_SYNC_LABEL}"
    [[ "${sync_cell}" != "Standalone" ]] && sync_cell="${sync_cell} (OK)"

    if [[ -n "${exit_ip}" ]]; then
        LAST_START_ROW="${id}|${code}|${name}|${port}|${exit_ip}|${sync_cell}|ok"
    else
        LAST_START_ROW="${id}|${code}|${name}|${port}|bootstrapping..|${sync_cell}|boot"
    fi
}

LAST_STOP_ROW=""

stop_location() {
    local id="$1"
    local reload_flag="${2:-reload}"
    local quiet_ui="${3:-verbose}"
    LAST_STOP_ROW=""

    local loc_line
    loc_line=$(get_location_by_id "${id}")
    if [[ -z "${loc_line}" ]]; then
        [[ "${quiet_ui}" != "quiet" ]] && log_err "Location ID #${id} not found."
        return 1
    fi
    IFS='|' read -r _ code name port <<< "${loc_line}"

    systemctl --no-ask-password stop "psiroute@${id}.service" 2>/dev/null || true
    systemctl --no-ask-password disable "psiroute@${id}.service" >/dev/null 2>&1 || true
    rm -f "${PSIROUTE_STATE_DIR}/pin_${id}.entry"
    panel_sync_remove "${code}" "${reload_flag}" "quiet"
    local sync_cell="${LAST_PANEL_SYNC_LABEL}"
    [[ "${sync_cell}" != "Standalone" ]] && sync_cell="${sync_cell} (Del)"
    LAST_STOP_ROW="${id}|${code}|${name}|${port}|STOPPED|${sync_cell}"
}

stop_all_locations() {
    local running_ids
    running_ids=$(get_running_node_ids)
    if [[ -z "${running_ids// /}" ]]; then
        log_warn "No active locations are running."
        return 0
    fi
    local stop_rows=()
    local count=0
    local id loc_line code name port
    for id in ${running_ids}; do
        loc_line=$(get_location_by_id "${id}")
        systemctl --no-ask-password stop "psiroute@${id}.service" 2>/dev/null || true
        systemctl --no-ask-password disable "psiroute@${id}.service" >/dev/null 2>&1 || true
        rm -f "${PSIROUTE_STATE_DIR}/pin_${id}.entry"
        if [[ -n "${loc_line}" ]]; then
            IFS='|' read -r _ code name port <<< "${loc_line}"
            stop_rows+=("${id}|${code}|${name}|${port}|STOPPED|")
            ((count++))
        fi
    done
    panel_sync_remove_all "quiet"
    local sync_cell="${LAST_PANEL_SYNC_LABEL}"
    [[ "${sync_cell}" != "Standalone" ]] && sync_cell="${sync_cell} (Del)"
    local final_rows=()
    local r
    for r in "${stop_rows[@]}"; do
        final_rows+=("${r}${sync_cell}")
    done
    print_stop_results_table final_rows "${count}"
}

auto_best_connect() {
    print_banner
    print_section_header "Auto-Best Quick Connect"

    echo -e "  ${C4}╭──────────────────────────────────────────────────────────────────────╮${NC}"
    echo -e "  ${C4}│${NC}  ${C1}Priority Pool :${NC}  ${C6}DE  |  NL  |  US  |  GB  |  FR  |  CH  |  SE  | AT${NC} ${C4}│${NC}"
    echo -e "  ${C4}│${NC}  ${C1}Engine        :${NC}  ${GRAY}Pure Psiphon  |  127.0.0.1 SOCKS5  |  ~10M RAM${NC}     ${C4}│${NC}"
    echo -e "  ${C4}╰──────────────────────────────────────────────────────────────────────╯${NC}"
    echo ""

    read -rp "$(echo -e "  ${C1}>${NC} ${C6}How many locations do you want to start? (1-5, default: 2):${NC} ")" count || exit 0
    count="${count:-2}"
    if ! [[ "${count}" =~ ^[0-9]+$ ]] || (( count < 1 || count > 5 )); then
        log_err "Please enter a number between 1 and 5."
        return 1
    fi

    local candidates=(1 2 3 4 5 7 8 12)
    local started=0
    local start_rows=()
    echo ""
    for id in "${candidates[@]}"; do
        (( started >= count )) && break
        if systemctl is-active --quiet "psiroute@${id}.service" 2>/dev/null; then
            continue
        fi
        if start_location "${id}" "no-reload" "quiet"; then
            ((started++))
            [[ -n "${LAST_START_ROW}" ]] && start_rows+=("${LAST_START_ROW}")
        elif [[ -n "${LAST_START_ROW}" ]]; then
            start_rows+=("${LAST_START_ROW}")
        fi
    done

    if (( started > 0 )); then
        panel_sync_reload_all
    fi

    if (( ${#start_rows[@]} > 0 )); then
        print_start_results_table start_rows "${started}"
    else
        log_warn "All top priority locations are already running."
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
    read -rp "$(echo -e "  ${C1}>${NC} ${C6}Enter Location ID(s)${NC} ${GRAY}(e.g. 1 or 1,2,5 or 1-3)${NC}: ")" input || exit 0
    [[ -z "${input}" ]] && return 0
    echo ""
    local ids
    ids=($(parse_id_list "${input}"))
    if (( ${#ids[@]} == 0 )); then
        log_warn "No valid Location IDs entered."
        return 0
    fi
    local started=0
    local start_rows=()
    for id in "${ids[@]}"; do
        if start_location "${id}" "no-reload" "quiet"; then
            [[ -n "${LAST_START_ROW}" ]] && start_rows+=("${LAST_START_ROW}")
            [[ "${LAST_START_ROW}" != *"|already" ]] && ((started++))
        elif [[ -n "${LAST_START_ROW}" ]]; then
            start_rows+=("${LAST_START_ROW}")
        fi
    done
    (( started > 0 )) && panel_sync_reload_all
    (( ${#start_rows[@]} > 0 )) && print_start_results_table start_rows "${started}"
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
    read -rp "$(echo -e "  ${C1}>${NC} ${C6}Enter Location ID(s) or type ${C1}all${NC} ${C6}to stop all${NC}: ")" input || exit 0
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
    local stop_rows=()
    for id in "${ids[@]}"; do
        if stop_location "${id}" "no-reload" "quiet"; then
            ((stopped++))
            [[ -n "${LAST_STOP_ROW}" ]] && stop_rows+=("${LAST_STOP_ROW}")
        fi
    done
    (( stopped > 0 )) && panel_sync_reload_all
    (( ${#stop_rows[@]} > 0 )) && print_stop_results_table stop_rows "${stopped}"
}

change_port_prompt() {
    print_banner
    print_section_header "Change Location SOCKS5 Port"
    list_locations_compact
    echo ""
    read -rp "$(echo -e "  ${C1}>${NC} ${C6}Location ID:${NC} ")" id || exit 0
    local loc_line
    loc_line=$(get_location_by_id "${id}")
    [[ -z "${loc_line}" ]] && { log_err "Invalid ID."; return 1; }
    IFS='|' read -r _ code name old_port <<< "${loc_line}"

    read -rp "$(echo -e "  ${C1}>${NC} ${C6}New Port [${PORT_MIN}-${PORT_MAX}]:${NC} ")" new_port || exit 0
    validate_port "${new_port}" || return 1

    update_location_field "${id}" 4 "${new_port}"
    local status_msg="Saved (node stopped)"
    if systemctl is-active --quiet "psiroute@${id}.service" 2>/dev/null; then
        systemctl --no-ask-password restart "psiroute@${id}.service"
        panel_sync_upsert "${code}" "${new_port}" "reload" "quiet"
        if [[ "${LAST_PANEL_SYNC_LABEL}" != "Standalone" ]]; then
            status_msg="Restarted | ${LAST_PANEL_SYNC_LABEL} OK"
        else
            status_msg="Service restarted"
        fi
    fi

    local card_title="Port Updated  |  ${name} (${code})"
    echo ""
    echo -e "  ${C4}╭──────────────────────────────────────────────────────────────────────╮${NC}"
    printf "  ${C4}│${NC}  ${BOLD}${C6}%-66s${NC}  ${C4}│${NC}\n" "${card_title:0:66}"
    echo -e "  ${C4}├──────────────┬────────────────────────┬──────────────────────────────┤${NC}"
    printf "  ${C4}│${NC}  ${BOLD}${C1}%-11s${NC} ${C4}│${NC}  ${BOLD}${C1}%-21s${NC} ${C4}│${NC}  ${BOLD}${C1}%-27s${NC} ${C4}│${NC}\n" \
        "OLD PORT" "NEW ENDPOINT" "STATUS"
    echo -e "  ${C4}├──────────────┼────────────────────────┼──────────────────────────────┤${NC}"
    printf "  ${C4}│${NC}  ${GRAY}%-11s${NC} ${C4}│${NC}  ${BGREEN}%-21s${NC} ${C4}│${NC}  ${TEAL}%-27s${NC} ${C4}│${NC}\n" \
        "${old_port}" "127.0.0.1:${new_port}" "${status_msg:0:27}"
    echo -e "  ${C4}╰──────────────┴────────────────────────┴──────────────────────────────╯${NC}"
}

write_probe_config() {
    local cfg_path="$1"
    local code="$2"
    local s_port="$3"
    local h_port="$4"
    local target_entry="${5:-}"
    if [[ -n "${target_entry}" ]]; then
        cat > "${cfg_path}" <<EOF
{
  "PropagationChannelId": "FFFFFFFFFFFFFFFF",
  "SponsorId": "FFFFFFFFFFFFFFFF",
  "TargetServerEntry": "${target_entry}",
  "LocalSocksProxyPort": ${s_port},
  "LocalHttpProxyPort": ${h_port},
  "UseIndistinguishableTLS": true
}
EOF
    else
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
  "UseIndistinguishableTLS": true,
  "EmitDiagnosticNotices": true,
  "ConnectionWorkerPoolSize": 4,
  "ConnectionWorkerPoolMaxSize": 4
}
EOF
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
    trap 'cleanup_probe; exit 0' HUP TERM
    trap 'cleanup_probe; trap "exit 0" HUP INT TERM; return 130' INT

    local seen_ips=" ${cur_ip} "
    local tried_entry_ips=" ${cur_ip} "
    local live_data_dir="${PSIROUTE_STATE_DIR}/data_${id}"
    local pin_file="${PSIROUTE_STATE_DIR}/pin_${id}.entry"
    local cached_list=""
    cached_list=$(find "${live_data_dir}" -type f -name 'remote_server_list' 2>/dev/null | head -n 1 || true)

    local pool_entries=()
    local pe
    while IFS= read -r pe; do
        [[ -n "${pe}" ]] && pool_entries+=("${pe}")
    done < <(python3 "${PSIROUTE_DIR}/core/server_entries.py" list "${code}" "${cur_ip}" "${live_data_dir}" 2>/dev/null | shuf 2>/dev/null || true)

    local pool_cursor=0

    while true; do
        [[ -t 0 ]] || { cleanup_probe; exit 0; }
        local cand_ip="" cand_ping="-" cand_geo="-" cand_entry=""
        local probe_socks probe_http
        probe_socks=$(find_free_probe_port)
        probe_http=$((probe_socks + 200))

        local attempt=0
        local max_pool_tries=5
        if (( ${#pool_entries[@]} > 0 && pool_cursor < ${#pool_entries[@]} )); then
            while (( attempt < max_pool_tries && pool_cursor < ${#pool_entries[@]} )); do
                local item="${pool_entries[$pool_cursor]}"
                ((pool_cursor++))
                local item_ip="${item%%|*}"
                local item_hex="${item#*|}"
                [[ "${tried_entry_ips}" == *" ${item_ip} "* ]] && continue
                tried_entry_ips+="${item_ip} "
                ((attempt++))

                if (( attempt == 1 )); then
                    log_info "Probing alternative ${code} server (${attempt}/${max_pool_tries}) without disconnecting live node..."
                else
                    log_info "Server unreachable or duplicate, probing next ${code} server (${attempt}/${max_pool_tries})..."
                fi

                rm -rf "${probe_dir}/data" "${probe_dir}/probe.log" "${probe_dir}/config.json"
                mkdir -p "${probe_dir}/data"
                write_probe_config "${probe_dir}/config.json" "${code}" "${probe_socks}" "${probe_http}" "${item_hex}"

                GOMAXPROCS=1 "${PSIROUTE_BIN}" -config "${probe_dir}/config.json" -dataRootDirectory "${probe_dir}/data" > "${probe_dir}/probe.log" 2>&1 &
                probe_pid=$!

                local waited=0
                cand_ip=""
                while (( waited < 16 )); do
                    sleep 2
                    waited=$((waited + 2))
                    kill -0 "${probe_pid}" 2>/dev/null || break
                    if grep -q '"count":1.*"noticeType":"Tunnels"' "${probe_dir}/probe.log" 2>/dev/null || (( waited >= 8 )); then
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
                    sleep 0.3
                    kill -9 "${probe_pid}" 2>/dev/null || true
                    wait "${probe_pid}" 2>/dev/null || true
                fi
                probe_pid=""

                if [[ -n "${cand_ip}" && "${seen_ips}" != *" ${cand_ip} "* ]]; then
                    seen_ips+="${cand_ip} "
                    cand_entry="${item_hex}"
                    break
                fi
                cand_ip=""
            done
        fi

        if [[ -z "${cand_ip}" ]]; then
            local fb_try=0
            while (( fb_try < 3 )); do
                ((fb_try++))
                log_info "Probing dynamic ${code} server (${fb_try}/3)..."
                rm -rf "${probe_dir}/data" "${probe_dir}/probe.log" "${probe_dir}/config.json"
                mkdir -p "${probe_dir}/data"
                [[ -n "${cached_list}" && -f "${cached_list}" ]] && cp -f "${cached_list}" "${probe_dir}/data/remote_server_list" 2>/dev/null || true
                write_probe_config "${probe_dir}/config.json" "${code}" "${probe_socks}" "${probe_http}" ""

                GOMAXPROCS=1 "${PSIROUTE_BIN}" -config "${probe_dir}/config.json" -dataRootDirectory "${probe_dir}/data" > "${probe_dir}/probe.log" 2>&1 &
                probe_pid=$!

                local waited=0
                cand_ip=""
                while (( waited < 20 )); do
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
                    sleep 0.3
                    kill -9 "${probe_pid}" 2>/dev/null || true
                    wait "${probe_pid}" 2>/dev/null || true
                fi
                probe_pid=""

                if [[ -n "${cand_ip}" && "${seen_ips}" != *" ${cand_ip} "* ]]; then
                    seen_ips+="${cand_ip} "
                    cand_entry=$(python3 "${PSIROUTE_DIR}/core/server_entries.py" find "${code}" "${cand_ip}" "${probe_dir}/probe.log" "${probe_dir}/data" 2>/dev/null || true)
                    break
                fi
                cand_ip=""
            done
        fi

        if [[ -z "${cand_ip}" ]]; then
            log_warn "Could not reach an alternative server right now. Current IP remains active."
            echo ""
            read -rp "$(echo -e "  ${C1}>${NC} ${C6}Try probing again? [y/N]:${NC} ")" retry_ans || { cleanup_probe; exit 0; }
            if [[ "${retry_ans,,}" == "y" || "${retry_ans,,}" == "yes" ]]; then
                echo ""
                continue
            fi
            cleanup_probe
            trap 'exit 0' HUP INT TERM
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

        read -rp "$(echo -e "  ${C1}>${NC} ${C6}Switch to NEW IP?${NC}  ${BGREEN}[y]${NC} ${C6}Apply${NC}  ${C4}│${NC}  ${AMBER}[n]${NC} ${C6}Next IP${NC}  ${C4}│${NC}  ${GRAY}[q] Cancel:${NC} ")" ans || { cleanup_probe; exit 0; }
        case "${ans,,}" in
            y|yes)
                echo ""
                log_info "Pinning & applying ${cand_ip} (${cand_geo}) to #${id} (${name})..."
                systemctl --no-ask-password stop "psiroute@${id}.service" 2>/dev/null || true
                if [[ -n "${cand_entry}" ]]; then
                    printf '%s\n' "${cand_entry}" > "${pin_file}"
                else
                    rm -f "${pin_file}"
                fi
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
                trap 'exit 0' HUP INT TERM

                if [[ -n "${final_ip}" ]]; then
                    local final_ping final_geo
                    final_ping=$(measure_ping_ms "${port}")
                    final_geo=$(fetch_geo_info "${final_ip}" 25)
                    echo ""
                    echo -e "  ${C4}╭──────────────────────────────────────────────────────────────────────╮${NC}"
                    printf "  ${C4}│${NC}  ${BGREEN}%-66s${NC}  ${C4}│${NC}\n" "Switched Successfully  |  ${name} (${code})  |  Port ${port}"
                    echo -e "  ${C4}├────────────┬──────────────────┬─────────┬────────────────────────────┤${NC}"
                    printf "  ${C4}│${NC}  ${BGREEN}%-9s${NC} ${C4}│${NC}  ${WHITE}%-15s${NC} ${C4}│${NC}  ${TEAL}%-6s${NC} ${C4}│${NC}  ${C6}%-25s${NC} ${C4}│${NC}\n" \
                        "ACTIVE" "${final_ip:0:15}" "${final_ping:0:6}" "${final_geo:0:25}"
                    echo -e "  ${C4}╰────────────┴──────────────────┴─────────┴────────────────────────────╯${NC}"
                else
                    log_ok "Switched ${name} (${code}) to pinned server profile (bootstrapping...)."
                fi
                return 0
                ;;
            n|no)
                echo ""
                continue
                ;;
            *)
                cleanup_probe
                trap 'exit 0' HUP INT TERM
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
    read -rp "$(echo -e "  ${C1}>${NC} ${C6}Enter Location ID to change IP:${NC} ")" id || exit 0
    [[ -z "${id}" ]] && return 0
    echo ""
    rotate_location_ip "${id}"
}
