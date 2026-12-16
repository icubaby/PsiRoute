#!/usr/bin/env bash

export PSIROUTE_WEB_CONF="${PSIROUTE_CONF_DIR}/web.conf"
export PSIROUTE_WEB_PORT_MIN=20000
export PSIROUTE_WEB_PORT_MAX=39999

detect_server_ip() {
    local ip=""
    ip=$(curl -4 -s --max-time 3 https://api.ipify.org 2>/dev/null | tr -d '[:space:]' || true)
    if ! [[ "${ip}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        ip=$(curl -4 -s --max-time 3 https://icanhazip.com 2>/dev/null | tr -d '[:space:]' || true)
    fi
    if ! [[ "${ip}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        ip=$(hostname -I 2>/dev/null | awk '{print $1}' || true)
    fi
    echo "${ip:-127.0.0.1}"
}

generate_random_web_port() {
    local tries=0 port
    while (( tries < 50 )); do
        ((tries++))
        port=$(python3 -c "import secrets; print(secrets.randbelow(${PSIROUTE_WEB_PORT_MAX} - ${PSIROUTE_WEB_PORT_MIN} + 1) + ${PSIROUTE_WEB_PORT_MIN})" 2>/dev/null || echo $((20000 + RANDOM % 20000)))
        if ! ss -tuln 2>/dev/null | awk '{print $5}' | grep -qE ":${port}$"; then
            echo "${port}"
            return 0
        fi
    done
    echo "28419"
}

generate_random_web_path() {
    local tok
    tok=$(python3 -c "import secrets; a='abcdefghjkmnpqrstuvwxyz23456789'; print('pr-' + ''.join(secrets.choice(a) for _ in range(16)))" 2>/dev/null || true)
    if [[ -z "${tok}" ]]; then
        tok="pr-$(tr -dc 'a-z0-9' </dev/urandom 2>/dev/null | head -c 16 || echo "panel$(date +%s)")"
    fi
    echo "${tok}"
}

ufw_allow_web_port() {
    local port="$1"
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
        ufw allow "${port}/tcp" comment "PsiRoute Web Panel" >/dev/null 2>&1 || true
    fi
}

ufw_delete_web_port() {
    local port="$1"
    if [[ -n "${port}" ]] && command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
        ufw delete allow "${port}/tcp" >/dev/null 2>&1 || true
    fi
}

load_web_config() {
    WEB_PORT=""
    WEB_PATH=""
    WEB_HOST_IP=""
    WEB_ENABLED="1"
    if [[ -f "${PSIROUTE_WEB_CONF}" ]]; then
        source "${PSIROUTE_WEB_CONF}" 2>/dev/null || true
    fi
}

save_web_config() {
    local w_port="$1"
    local w_path="$2"
    local w_ip="$3"
    local w_en="${4:-1}"
    cat > "${PSIROUTE_WEB_CONF}" <<EOF
WEB_PORT="${w_port}"
WEB_PATH="${w_path}"
WEB_HOST_IP="${w_ip}"
WEB_ENABLED="${w_en}"
EOF
    chmod 600 "${PSIROUTE_WEB_CONF}"
}

init_web_config() {
    load_web_config
    local changed=0
    if [[ -z "${WEB_PORT}" || ! "${WEB_PORT}" =~ ^[0-9]+$ ]]; then
        WEB_PORT=$(generate_random_web_port)
        changed=1
    fi
    if [[ -z "${WEB_PATH}" ]]; then
        WEB_PATH=$(generate_random_web_path)
        changed=1
    fi
    if [[ -z "${WEB_HOST_IP}" || "${WEB_HOST_IP}" == "127.0.0.1" ]]; then
        WEB_HOST_IP=$(detect_server_ip)
        changed=1
    fi
    if (( changed == 1 )) || [[ ! -f "${PSIROUTE_WEB_CONF}" ]]; then
        save_web_config "${WEB_PORT}" "${WEB_PATH}" "${WEB_HOST_IP}" "${WEB_ENABLED:-1}"
        ufw_allow_web_port "${WEB_PORT}"
    fi
}

get_web_panel_url() {
    load_web_config
    if [[ -n "${WEB_PORT}" && -n "${WEB_PATH}" ]]; then
        echo "http://${WEB_HOST_IP:-127.0.0.1}:${WEB_PORT}/${WEB_PATH}/"
    fi
}

install_web_systemd_service() {
    cat > /etc/systemd/system/psiroute-web.service <<EOF
[Unit]
Description=PsiRoute Web Panel
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/python3 ${PSIROUTE_DIR}/web/server.py
Restart=always
RestartSec=3
Nice=10
IOSchedulingClass=best-effort
IOSchedulingPriority=7
OOMScoreAdjust=100

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
}

ensure_web_panel_running() {
    command -v python3 >/dev/null 2>&1 || return 0
    [[ ! -f "${PSIROUTE_DIR}/web/server.py" ]] && return 0
    init_web_config
    install_web_systemd_service
    load_web_config
    if [[ "${WEB_ENABLED:-1}" == "1" ]]; then
        ufw_allow_web_port "${WEB_PORT}"
        systemctl --no-ask-password enable psiroute-web.service >/dev/null 2>&1 || true
        systemctl --no-ask-password restart psiroute-web.service >/dev/null 2>&1 || true
    fi
}

validate_web_port() {
    local port="$1"
    if ! [[ "${port}" =~ ^[0-9]+$ ]]; then
        log_err "Port must be a numeric value."
        return 1
    fi
    if (( port < 1024 || port > 65000 )); then
        log_err "Port must be between 1024 and 65000."
        return 1
    fi
    if ss -tuln 2>/dev/null | awk '{print $5}' | grep -qE ":${port}$"; then
        log_err "Port ${port} is already in use on this server."
        return 1
    fi
    if [[ -f "${PSIROUTE_LOCATIONS_DB}" ]] && awk -F'|' -v p="${port}" -v off="${HTTP_PORT_OFFSET}" \
        '$4 == p || ($4 + off) == p {found=1} END {exit !found}' "${PSIROUTE_LOCATIONS_DB}"; then
        log_err "Port ${port} conflicts with a PsiRoute proxy port."
        return 1
    fi
    return 0
}

web_panel_menu() {
    while true; do
        [[ -t 0 ]] || exit 0
        print_banner
        print_section_header "Web Panel Management"
        init_web_config
        load_web_config

        local state="STOPPED" state_col="${BRED}"
        if systemctl is-active --quiet psiroute-web.service 2>/dev/null; then
            state="RUNNING"
            state_col="${BGREEN}"
        fi
        local full_url="http://${WEB_HOST_IP}:${WEB_PORT}/${WEB_PATH}/"

        echo -e "  ${C4}╭──────────────────────────────────────────────────────────────────────╮${NC}"
        printf "  ${C4}│${NC}  ${C1}Status :${NC} ${state_col}%-8s${NC}  ${C4}│${NC}  ${C1}Port :${NC} ${C6}%-8s${NC}  ${C4}│${NC}  ${C1}Auth :${NC} ${TEAL}%-18s${NC} ${C4}│${NC}\n" \
            "${state}" "${WEB_PORT}" "Secret URL Path"
        echo -e "  ${C4}├──────────────────────────────────────────────────────────────────────┤${NC}"
        printf "  ${C4}│${NC}  ${C1}URL    :${NC} ${WHITE}%-58s${NC} ${C4}│${NC}\n" "${full_url:0:58}"
        echo -e "  ${C4}├──────────────────────────────────────────────────────────────────────┤${NC}"
        printf "  ${C4}│${NC}   ${BGREEN}[1]${NC}  ${C6}%-22s${NC} ${GRAY}%-38s${NC} ${C4}│${NC}\n" "Start / Restart Web" "Enable and launch Web Panel service"
        printf "  ${C4}│${NC}   ${BRED}[2]${NC}  ${C6}%-22s${NC} ${GRAY}%-38s${NC} ${C4}│${NC}\n" "Stop Web Panel" "Disable Web Panel until re-enabled"
        printf "  ${C4}│${NC}   ${AMBER}[3]${NC}  ${C6}%-22s${NC} ${GRAY}%-38s${NC} ${C4}│${NC}\n" "Regenerate Secret URL" "Create a new unique private link"
        printf "  ${C4}│${NC}   ${C1}[4]${NC}  ${C6}%-22s${NC} ${GRAY}%-38s${NC} ${C4}│${NC}\n" "Change Web Port" "Set custom port (or random free port)"
        printf "  ${C4}│${NC}   ${GRAY}[0]  %-61s${NC} ${C4}│${NC}\n" "Back to Main Menu"
        echo -e "  ${C4}╰──────────────────────────────────────────────────────────────────────╯${NC}"
        echo ""
        read -rp "$(echo -e "  ${C1}>${NC} ${C6}Select [0-4]:${NC} ")" w_choice || exit 0

        case "${w_choice}" in
            1)
                save_web_config "${WEB_PORT}" "${WEB_PATH}" "${WEB_HOST_IP}" "1"
                install_web_systemd_service
                ufw_allow_web_port "${WEB_PORT}"
                systemctl --no-ask-password enable psiroute-web.service >/dev/null 2>&1 || true
                systemctl --no-ask-password restart psiroute-web.service
                log_ok "Web Panel is running at: http://${WEB_HOST_IP}:${WEB_PORT}/${WEB_PATH}/"
                pause_prompt
                ;;
            2)
                save_web_config "${WEB_PORT}" "${WEB_PATH}" "${WEB_HOST_IP}" "0"
                systemctl --no-ask-password stop psiroute-web.service 2>/dev/null || true
                systemctl --no-ask-password disable psiroute-web.service >/dev/null 2>&1 || true
                log_ok "Web Panel stopped."
                pause_prompt
                ;;
            3)
                local new_path
                new_path=$(generate_random_web_path)
                save_web_config "${WEB_PORT}" "${new_path}" "${WEB_HOST_IP}" "${WEB_ENABLED}"
                if systemctl is-active --quiet psiroute-web.service 2>/dev/null; then
                    systemctl --no-ask-password restart psiroute-web.service
                fi
                log_ok "New private URL: http://${WEB_HOST_IP}:${WEB_PORT}/${new_path}/"
                pause_prompt
                ;;
            4)
                echo ""
                read -rp "$(echo -e "  ${C1}>${NC} ${C6}New Port (leave blank for random):${NC} ")" new_wp || exit 0
                if [[ -z "${new_wp}" ]]; then
                    new_wp=$(generate_random_web_port)
                else
                    validate_web_port "${new_wp}" || { pause_prompt; continue; }
                fi
                local old_wp="${WEB_PORT}"
                save_web_config "${new_wp}" "${WEB_PATH}" "${WEB_HOST_IP}" "${WEB_ENABLED}"
                ufw_delete_web_port "${old_wp}"
                ufw_allow_web_port "${new_wp}"
                if systemctl is-active --quiet psiroute-web.service 2>/dev/null; then
                    systemctl --no-ask-password restart psiroute-web.service
                fi
                log_ok "Web Panel moved to: http://${WEB_HOST_IP}:${new_wp}/${WEB_PATH}/"
                pause_prompt
                ;;
            0|q|Q|"")
                return 0
                ;;
            *)
                log_warn "Invalid selection."
                sleep 1
                ;;
        esac
    done
}
