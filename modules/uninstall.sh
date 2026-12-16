#!/usr/bin/env bash

uninstall_psiroute() {
    print_banner
    print_section_header "Uninstall PsiRoute"
    echo -e "  ${C4}╭──────────────────────────────────────────────────────────────────────╮${NC}"
    echo -e "  ${C4}│${NC}  ${BRED}WARNING: Complete PsiRoute Removal${NC}                                  ${C4}│${NC}"
    echo -e "  ${C4}├──────────────────────────────────────────────────────────────────────┤${NC}"
    echo -e "  ${C4}│${NC}  ${C6}- Stops and disables all psiroute@*, watchdog & web panel services${NC}  ${C4}│${NC}"
    echo -e "  ${C4}│${NC}  ${C6}- Removes PsiRoute-* outbounds from detected VPN panels${NC}             ${C4}│${NC}"
    echo -e "  ${C4}│${NC}  ${C6}- Deletes psiphon-core binary, configs, cache, logs & 'pr' command${NC}  ${C4}│${NC}"
    echo -e "  ${C4}╰──────────────────────────────────────────────────────────────────────╯${NC}"
    echo ""

    read -rp "$(echo -e "  ${C1}>${NC} ${C6}Type ${WHITE}YES${C6} to confirm complete removal:${NC} ")" confirm || exit 0
    if [[ "${confirm,,}" != "yes" && "${confirm,,}" != "y" ]]; then
        log_info "Uninstall cancelled."
        return 0
    fi

    echo ""
    log_info "Stopping all PsiRoute services..."
    if declare -F load_web_config >/dev/null 2>&1; then
        load_web_config
        ufw_delete_web_port "${WEB_PORT:-}"
    fi
    systemctl --no-ask-password stop 'psiroute@*' psiroute-watchdog.timer psiroute-watchdog.service psiroute-web.service 2>/dev/null || true
    systemctl --no-ask-password disable 'psiroute@*' psiroute-watchdog.timer psiroute-web.service 2>/dev/null || true
    panel_sync_remove_all "quiet"

    log_info "Removing systemd unit files..."
    rm -f /etc/systemd/system/psiroute@.service \
          /etc/systemd/system/psiroute-watchdog.service \
          /etc/systemd/system/psiroute-watchdog.timer \
          /etc/systemd/system/psiroute-web.service \
          /etc/systemd/system/multi-user.target.wants/psiroute@*.service \
          /etc/systemd/system/multi-user.target.wants/psiroute-web.service \
          /etc/systemd/system/timers.target.wants/psiroute-watchdog.timer
    systemctl daemon-reload

    log_info "Removing installed binaries, cache, configs and logs..."
    rm -f /usr/local/bin/pr /tmp/psiphon.zip /tmp/pr_*
    rm -rf "${PSIROUTE_CONF_DIR}" "${PSIROUTE_STATE_DIR}" \
           "${PSIROUTE_LOG_DIR}" "${PSIROUTE_DIR}"

    echo ""
    echo -e "  ${C4}╭──────────────────────────────────────────────────────────────────────╮${NC}"
    echo -e "  ${C4}│${NC}  ${BGREEN}[OK]${NC} ${C6}PsiRoute and all downloaded files have been cleanly removed.${NC}   ${C4}│${NC}"
    echo -e "  ${C4}╰──────────────────────────────────────────────────────────────────────╯${NC}"
    exit 0
}
