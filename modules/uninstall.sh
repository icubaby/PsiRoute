#!/usr/bin/env bash

uninstall_psiroute() {
    print_banner
    print_section_header "Uninstall PsiRoute"
    echo -e "  ${BRED}WARNING:${NC} ${C6}This will stop all active nodes, remove systemd units,"
    echo -e "  downloaded Psiphon core binary, configs, logs, and the 'pr' command.${NC}\n"

    read -rp "$(echo -e "  ${C1}>${NC} ${C6}Type ${WHITE}YES${C6} to confirm complete removal:${NC} ")" confirm
    if [[ "${confirm,,}" != "yes" && "${confirm,,}" != "y" ]]; then
        log_info "Uninstall cancelled."
        return 0
    fi

    log_info "Stopping all PsiRoute services..."
    systemctl --no-ask-password stop 'psiroute@*' psiroute-watchdog.timer psiroute-watchdog.service 2>/dev/null || true
    systemctl --no-ask-password disable 'psiroute@*' psiroute-watchdog.timer 2>/dev/null || true
    panel_sync_remove_all

    log_info "Removing systemd unit files..."
    rm -f /etc/systemd/system/psiroute@.service \
          /etc/systemd/system/psiroute-watchdog.service \
          /etc/systemd/system/psiroute-watchdog.timer \
          /etc/systemd/system/multi-user.target.wants/psiroute@*.service \
          /etc/systemd/system/timers.target.wants/psiroute-watchdog.timer
    systemctl daemon-reload

    log_info "Removing installed binaries, cache, configs and logs..."
    rm -f /usr/local/bin/pr /tmp/psiphon.zip /tmp/pr_*
    rm -rf "${PSIROUTE_CONF_DIR}" "${PSIROUTE_STATE_DIR}" \
           "${PSIROUTE_LOG_DIR}" "${PSIROUTE_DIR}"

    echo -e "\n  ${BGREEN}[OK]${NC} ${C6}PsiRoute and all downloaded files have been completely removed.${NC}"
    exit 0
}
