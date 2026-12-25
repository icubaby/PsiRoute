#!/usr/bin/env bash

trim_large_logs() {
    local f size
    for f in "${PSIROUTE_LOG_DIR}"/*.log; do
        [[ ! -f "${f}" ]] && continue
        size=$(stat -c%s "${f}" 2>/dev/null || echo 0)
        if (( size > 2097152 )); then
            tail -c 65536 "${f}" > "${f}.tmp" 2>/dev/null && mv -f "${f}.tmp" "${f}" 2>/dev/null || true
        fi
    done
}

run_watchdog_check() {
    trim_large_logs

    local running_ids
    running_ids=$(get_running_node_ids)
    [[ -z "${running_ids// /}" ]] && return 0

    local now_us
    now_us=$(awk '{printf "%.0f", $1*1000000}' /proc/uptime)

    for id in ${running_ids}; do
        (
            local active_ts
            active_ts=$(systemctl show -p ActiveEnterTimestampMonotonic --value "psiroute@${id}.service" 2>/dev/null || echo 0)
            if [[ -n "${active_ts}" && "${active_ts}" -gt 0 ]]; then
                local age_s=$(( (now_us - active_ts) / 1000000 ))
                (( age_s < 45 )) && exit 0
            fi

            local loc_line
            loc_line=$(get_location_by_id "${id}")
            [[ -z "${loc_line}" ]] && exit 0
            IFS='|' read -r _ code _ port <<< "${loc_line}"

            local ip
            ip=$(fetch_exit_ip "${port}" 5 || true)
            if [[ -z "${ip}" ]]; then
                sleep 2
                ip=$(fetch_exit_ip "${port}" 5 || true)
                if [[ -z "${ip}" ]]; then
                    local pin_file="${PSIROUTE_STATE_DIR}/pin_${id}.entry"
                    local fail_file="${PSIROUTE_STATE_DIR}/pin_fail_${id}"
                    if [[ -f "${pin_file}" ]]; then
                        local fails=0
                        [[ -f "${fail_file}" ]] && fails=$(cat "${fail_file}" 2>/dev/null || echo 0)
                        [[ "${fails}" =~ ^[0-9]+$ ]] || fails=0
                        ((fails++))
                        if (( fails >= 2 )); then
                            rm -f "${pin_file}" "${fail_file}"
                            echo "[$(date)] AUTO-RECONNECT: Pinned server for #${id} (${code}) unreachable. Clearing pin & reconnecting..." >> "${PSIROUTE_LOG_DIR}/watchdog.log"
                        else
                            echo "${fails}" > "${fail_file}"
                            echo "[$(date)] AUTO-RECONNECT: Node #${id} (${code}) on :${port} dropped. Reconnecting pinned server..." >> "${PSIROUTE_LOG_DIR}/watchdog.log"
                        fi
                    else
                        echo "[$(date)] AUTO-RECONNECT: Node #${id} (${code}) on :${port} dropped. Reconnecting..." >> "${PSIROUTE_LOG_DIR}/watchdog.log"
                    fi
                    systemctl --no-ask-password restart "psiroute@${id}.service"
                fi
            else
                rm -f "${PSIROUTE_STATE_DIR}/pin_fail_${id}"
            fi
        ) &
    done
    wait
}

ensure_watchdog_running() {
    local interval="${WATCHDOG_INTERVAL:-90}"
    if systemctl is-active --quiet psiroute-watchdog.timer 2>/dev/null; then
        return 0
    fi

    cat > /etc/systemd/system/psiroute-watchdog.service <<EOF
[Unit]
Description=PsiRoute Automatic Fixed-Location Reconnect

[Service]
Type=oneshot
ExecStart=${PSIROUTE_DIR}/bin/pr --watchdog-run
EOF

    cat > /etc/systemd/system/psiroute-watchdog.timer <<EOF
[Unit]
Description=Run PsiRoute Auto-Reconnect Check every ${interval}s

[Timer]
OnBootSec=60
OnUnitActiveSec=${interval}s
AccuracySec=10s

[Install]
WantedBy=timers.target
EOF

    systemctl daemon-reload
    systemctl --no-ask-password enable --now psiroute-watchdog.timer >/dev/null 2>&1 || true
}
