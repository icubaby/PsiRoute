#!/usr/bin/env bash

run_speed_and_ping_test() {
    print_banner
    print_section_header "Speed, Ping & Packet Loss Test"

    local running_ids
    running_ids=" $(get_running_node_ids) "
    if [[ -z "${running_ids// /}" ]]; then
        log_warn "No active locations to test. Start at least one location first."
        return 0
    fi

    echo -e "  ${C4}╭──────┬───────┬─────────────────┬─────────┬───────┬────────────┬──────────────────────────────╮${NC}"
    printf "  ${C4}│${NC} ${BOLD}${C1}%-4s${NC} ${C4}│${NC} ${BOLD}${C1}%-5s${NC} ${C4}│${NC} ${BOLD}${C1}%-15s${NC} ${C4}│${NC} ${BOLD}${C1}%-7s${NC} ${C4}│${NC} ${BOLD}${C1}%-5s${NC} ${C4}│${NC} ${BOLD}${C1}%-10s${NC} ${C4}│${NC} ${BOLD}${C1}%-28s${NC} ${C4}│${NC}\n" \
        "CODE" "PORT" "EXIT IP" "PING" "LOSS" "DL SPEED" "CITY / DATACENTER"
    echo -e "  ${C4}├──────┼───────┼─────────────────┼─────────┼───────┼────────────┼──────────────────────────────┤${NC}"

    while IFS='|' read -r id code name port; do
        [[ -z "${id}" ]] && continue
        [[ "${running_ids}" != *" ${id} "* ]] && continue

        local proxy="127.0.0.1:${port}"
        local ip
        ip=$(fetch_exit_ip "${port}" 5 || echo "FAIL")

        if [[ "${ip}" == "FAIL" || -z "${ip}" ]]; then
            printf "  ${C4}│${NC} ${C1}%-4s${NC} ${C4}│${NC} ${C6}%-5s${NC} ${C4}│${NC} ${BRED}%-15s${NC} ${C4}│${NC} ${GRAY}%-7s${NC} ${C4}│${NC} ${BRED}%-5s${NC} ${C4}│${NC} ${GRAY}%-10s${NC} ${C4}│${NC} ${GRAY}%-28s${NC} ${C4}│${NC}\n" \
                "${code}" "${port}" "UNREACHABLE" "-" "100%" "-" "-"
            continue
        fi

        local ok_cnt=0 total_ms=0 probe_i=0
        for probe_i in 1 2 3 4 5; do
            local probe_out p_code p_time p_ms
            probe_out=$(LC_ALL=C curl -o /dev/null -s -w '%{http_code} %{time_starttransfer}' --max-time 3 --socks5-hostname "${proxy}" https://cp.cloudflare.com/generate_204 2>/dev/null || true)
            read -r p_code p_time <<< "${probe_out:-000 0}"
            p_ms=$(LC_ALL=C awk -v t="${p_time:-0}" 'BEGIN {printf "%.0f", t*1000}')
            if [[ "${p_code}" == "204" ]] && (( p_ms > 0 )); then
                ((ok_cnt++))
                total_ms=$((total_ms + p_ms))
            fi
        done

        local loss=$(( ((5 - ok_cnt) * 100) / 5 ))
        local avg_ms="-"
        if (( ok_cnt > 0 )); then
            avg_ms="$((total_ms / ok_cnt))ms"
        fi

        local loss_color="${BGREEN}"
        (( loss > 0 && loss < 50 )) && loss_color="${YELLOW}"
        (( loss >= 50 )) && loss_color="${BRED}"

        local dl_stats speed_mbps
        dl_stats=$(LC_ALL=C curl -o /dev/null -s -w '%{size_download} %{time_total} %{time_starttransfer}' --max-time 10 --socks5-hostname "${proxy}" "https://speed.cloudflare.com/__down?bytes=25000000" 2>/dev/null || true)
        speed_mbps=$(printf '%s\n' "${dl_stats:-0 0 0}" | LC_ALL=C awk 'NR==1 {dt=$2-$3; if ($1>0 && dt>0.05) printf "%.1f Mbps", ($1*8)/(dt*1000000); else if ($1>0 && $2>0) printf "%.1f Mbps", ($1*8)/($2*1000000); else print "0.0 Mbps"}')

        local geo_info
        geo_info=$(fetch_geo_info "${ip}" 28)

        printf "  ${C4}│${NC} ${C1}%-4s${NC} ${C4}│${NC} ${C6}%-5s${NC} ${C4}│${NC} ${C6}%-15s${NC} ${C4}│${NC} ${C6}%-7s${NC} ${C4}│${NC} ${loss_color}%-5s${NC} ${C4}│${NC} ${TEAL}%-10s${NC} ${C4}│${NC} ${GRAY}%-28s${NC} ${C4}│${NC}\n" \
            "${code}" "${port}" "${ip:0:15}" "${avg_ms:0:7}" "${loss}%" "${speed_mbps:0:10}" "${geo_info:0:28}"
    done < "${PSIROUTE_LOCATIONS_DB}"

    echo -e "  ${C4}╰──────┴───────┴─────────────────┴─────────┴───────┴────────────┴──────────────────────────────╯${NC}"
}

update_psiroute() {
    print_banner
    print_section_header "Update PsiRoute"

    log_info "Current version: PsiRoute v${PSIROUTE_VERSION}"
    log_info "Downloading latest version from GitHub (icubaby/PsiRoute)..."
    local tmp_dir
    tmp_dir=$(mktemp -d)

    if ! curl -fsSL "https://github.com/icubaby/PsiRoute/archive/refs/heads/main.tar.gz" -o "${tmp_dir}/pr.tar.gz" 2>/dev/null; then
        log_err "Failed to download update from GitHub. Check server internet connection."
        rm -rf "${tmp_dir}"
        return 1
    fi

    if ! tar -xzf "${tmp_dir}/pr.tar.gz" -C "${tmp_dir}" 2>/dev/null; then
        log_err "Failed to extract update package."
        rm -rf "${tmp_dir}"
        return 1
    fi

    local src_dir="${tmp_dir}/PsiRoute-main"
    if [[ ! -f "${src_dir}/bin/pr" ]]; then
        log_err "Invalid update archive structure."
        rm -rf "${tmp_dir}"
        return 1
    fi

    mkdir -p "${PSIROUTE_DIR}/bin" "${PSIROUTE_DIR}/core" "${PSIROUTE_DIR}/modules" "${PSIROUTE_DIR}/web"
    cp -f "${src_dir}/bin/pr" "${PSIROUTE_DIR}/bin/pr"
    cp -f "${src_dir}/core/"*.sh "${PSIROUTE_DIR}/core/"
    [[ -f "${src_dir}/core/server_entries.py" ]] && cp -f "${src_dir}/core/server_entries.py" "${PSIROUTE_DIR}/core/server_entries.py"
    cp -f "${src_dir}/modules/"*.sh "${PSIROUTE_DIR}/modules/"
    if [[ -d "${src_dir}/web" ]]; then
        cp -f "${src_dir}/web/"* "${PSIROUTE_DIR}/web/"
        [[ -f "${PSIROUTE_DIR}/web/server.py" ]] && chmod +x "${PSIROUTE_DIR}/web/server.py"
    fi
    chmod +x "${PSIROUTE_DIR}/bin/pr" "${PSIROUTE_DIR}/core/"*.sh "${PSIROUTE_DIR}/modules/"*.sh
    [[ -f "${PSIROUTE_DIR}/core/server_entries.py" ]] && chmod +x "${PSIROUTE_DIR}/core/server_entries.py"
    ln -sf "${PSIROUTE_DIR}/bin/pr" /usr/local/bin/pr
    rm -rf "${tmp_dir}"

    source "${PSIROUTE_DIR}/core/common.sh"
    source "${PSIROUTE_DIR}/modules/locations.sh"
    source "${PSIROUTE_DIR}/modules/web.sh"
    source "${PSIROUTE_DIR}/core/service.sh"
    source "${PSIROUTE_DIR}/modules/watchdog.sh"

    sync_locations_db
    install_systemd_template
    ensure_watchdog_running
    ensure_web_panel_running

    local running_ids
    running_ids=$(get_running_node_ids)

    if [[ "$(cat "${PSIROUTE_DIR}/bin/.core_engine" 2>/dev/null || true)" != "psiphon-tunnel-core-x86_64-unpacked" ]] || grep -qa 'UPX!' "${PSIROUTE_DIR}/bin/psiphon-core" 2>/dev/null; then
        log_info "Optimizing official psiphon-tunnel-core binary (low-RAM shared ELF)..."
        for id in ${running_ids}; do
            systemctl --no-ask-password stop "psiroute@${id}.service" 2>/dev/null || true
        done
        if [[ ! -x "${PSIROUTE_DIR}/bin/psiphon-core" ]]; then
            local tmp_bin
            tmp_bin=$(mktemp)
            if curl -fsSL "${PSIROUTE_BIN_URL}" -o "${tmp_bin}" 2>/dev/null; then
                mv -f "${tmp_bin}" "${PSIROUTE_DIR}/bin/psiphon-core"
                chmod +x "${PSIROUTE_DIR}/bin/psiphon-core"
            else
                rm -f "${tmp_bin}"
                log_warn "Could not download psiphon-tunnel-core binary. Retry update later."
            fi
        fi
        unpack_psiphon_binary "${PSIROUTE_DIR}/bin/psiphon-core"
        if ! grep -qa 'UPX!' "${PSIROUTE_DIR}/bin/psiphon-core" 2>/dev/null; then
            echo "psiphon-tunnel-core-x86_64-unpacked" > "${PSIROUTE_DIR}/bin/.core_engine"
            log_ok "Core binary unpacked for low-RAM shared memory."
        else
            log_warn "Binary unpack skipped (will retry automatically on node start)."
        fi
        rm -rf "${PSIROUTE_STATE_DIR}"/cache_*
    fi

    if [[ -n "${running_ids// /}" ]]; then
        log_info "Reloading active node(s) with updated core..."
        for id in ${running_ids}; do
            systemctl --no-ask-password restart "psiroute@${id}.service" 2>/dev/null || true
        done
    fi

    echo ""
    echo -e "  ${C4}╭──────────────────────────────────────────────────────────────────────╮${NC}"
    printf "  ${C4}│${NC}  ${BGREEN}[OK]${NC} ${C6}%-60s${NC}  ${C4}│${NC}\n" "PsiRoute v${PSIROUTE_VERSION} updated! Ports & active nodes kept."
    echo -e "  ${C4}╰──────────────────────────────────────────────────────────────────────╯${NC}"
    sleep 1
    [[ -t 0 ]] && exec /usr/local/bin/pr
    exit 0
}
