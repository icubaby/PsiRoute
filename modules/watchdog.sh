#!/usr/bin/env bash

run_watchdog_check() {
    local running_ids
    running_ids=$(get_running_node_ids)
    [[ -z "${running_ids// /}" ]] && return 0

    for id in ${running_ids}; do
        (
            local loc_line
            loc_line=$(get_location_by_id "${id}")
            [[ -z "${loc_line}" ]] && exit 0
            IFS='|' read -r _ code _ port <<< "${loc_line}"

            local ip
            ip=$(curl -s --max-time 5 --socks5-hostname "127.0.0.1:${port}" https://api.ipify.org 2>/dev/null || true)
            if [[ -z "${ip}" ]]; then
                sleep 2
                ip=$(curl -s --max-time 5 --socks5-hostname "127.0.0.1:${port}" https://icanhazip.com 2>/dev/null || true)
                if [[ -z "${ip}" ]]; then
                    echo "[$(date)] AUTO-RECONNECT: Node #${id} (${code}) on :${port} dropped. Reconnecting..." >> "${PSIROUTE_LOG_DIR}/watchdog.log"
                    systemctl --no-ask-password restart "psiroute@${id}.service"
                fi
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
