#!/usr/bin/env bash

XUI_DB="/etc/x-ui/x-ui.db"
MARZBAN_CFG="/var/lib/marzban/xray_config.json"
PASARGUARD_CFG="/var/lib/pasarguard/xray_config.json"
MARZNESHIN_CFG="/var/lib/marzneshin/xray_config.json"

PANEL_DIRTY_XUI=0
PANEL_DIRTY_MARZBAN=0
PANEL_DIRTY_PASARGUARD=0
PANEL_DIRTY_MARZNESHIN=0
LAST_PANEL_SYNC_LABEL="Standalone"

detect_installed_panels() {
    local found=()
    [[ -f "${XUI_DB}" ]] && found+=("3x-ui")
    [[ -f "${MARZBAN_CFG}" ]] && found+=("Marzban")
    [[ -f "${PASARGUARD_CFG}" ]] && found+=("PasarGuard")
    [[ -f "${MARZNESHIN_CFG}" ]] && found+=("Marzneshin")
    echo "${found[*]}"
}

backup_panel_file() {
    local target="$1"
    [[ ! -f "${target}" ]] && return 0
    [[ ! -f "${target}.psiroute.orig.bak" ]] && cp -f "${target}" "${target}.psiroute.orig.bak" 2>/dev/null || true
    cp -f "${target}" "${target}.psiroute.bak" 2>/dev/null || true
}

reload_panel_service() {
    local panel="$1"
    case "${panel}" in
        3x-ui)
            if systemctl is-active --quiet x-ui 2>/dev/null; then
                timeout 15 systemctl --no-ask-password restart x-ui </dev/null >/dev/null 2>&1 || true
            fi
            ;;
        Marzban)
            if [[ -f /opt/marzban/docker-compose.yml ]]; then
                timeout 20 docker compose -f /opt/marzban/docker-compose.yml restart </dev/null >/dev/null 2>&1 || true
            elif command -v marzban >/dev/null 2>&1; then
                timeout 15 marzban restart </dev/null >/dev/null 2>&1 || true
            fi
            ;;
        PasarGuard)
            if [[ -f /opt/pasarguard/docker-compose.yml ]]; then
                timeout 20 docker compose -f /opt/pasarguard/docker-compose.yml restart </dev/null >/dev/null 2>&1 || true
            elif command -v pasarguard >/dev/null 2>&1; then
                timeout 15 pasarguard restart </dev/null >/dev/null 2>&1 || true
            fi
            ;;
        Marzneshin)
            if [[ -f /etc/opt/marzneshin/docker-compose.yml ]]; then
                timeout 20 docker compose -f /etc/opt/marzneshin/docker-compose.yml restart </dev/null >/dev/null 2>&1 || true
            elif command -v marzneshin >/dev/null 2>&1; then
                timeout 15 marzneshin restart </dev/null >/dev/null 2>&1 || true
            fi
            ;;
    esac
}

mark_panel_dirty() {
    case "$1" in
        3x-ui)      PANEL_DIRTY_XUI=1 ;;
        Marzban)    PANEL_DIRTY_MARZBAN=1 ;;
        PasarGuard) PANEL_DIRTY_PASARGUARD=1 ;;
        Marzneshin) PANEL_DIRTY_MARZNESHIN=1 ;;
    esac
}

panel_sync_reload_all() {
    if (( PANEL_DIRTY_XUI == 1 )); then
        reload_panel_service "3x-ui"
        PANEL_DIRTY_XUI=0
    fi
    if (( PANEL_DIRTY_MARZBAN == 1 )); then
        reload_panel_service "Marzban"
        PANEL_DIRTY_MARZBAN=0
    fi
    if (( PANEL_DIRTY_PASARGUARD == 1 )); then
        reload_panel_service "PasarGuard"
        PANEL_DIRTY_PASARGUARD=0
    fi
    if (( PANEL_DIRTY_MARZNESHIN == 1 )); then
        reload_panel_service "Marzneshin"
        PANEL_DIRTY_MARZNESHIN=0
    fi
}

append_sync_label() {
    local name="$1"
    if [[ "${LAST_PANEL_SYNC_LABEL}" == "Standalone" || -z "${LAST_PANEL_SYNC_LABEL}" ]]; then
        LAST_PANEL_SYNC_LABEL="${name}"
    else
        LAST_PANEL_SYNC_LABEL="${LAST_PANEL_SYNC_LABEL}+${name}"
    fi
}

json_file_upsert_outbound() {
    local cfg_file="$1"
    local tag="$2"
    local port="$3"
    local panel_name="$4"
    local reload_flag="${5:-reload}"
    local quiet_flag="${6:-verbose}"

    [[ ! -f "${cfg_file}" ]] && return 0
    if ! command -v jq >/dev/null 2>&1; then
        [[ "${quiet_flag}" != "quiet" ]] && log_warn "Detected ${panel_name} but 'jq' is not installed; skipping auto-sync."
        return 0
    fi

    backup_panel_file "${cfg_file}"
    local tmp_json
    tmp_json=$(mktemp)

    if jq --arg tag "${tag}" --argjson port "${port}" '
        .outbounds = (
            ((.outbounds // []) | map(select(.tag != $tag))) +
            [{
                "tag": $tag,
                "protocol": "socks",
                "settings": {
                    "servers": [{
                        "address": "127.0.0.1",
                        "port": $port
                    }]
                }
            }]
        )
    ' "${cfg_file}" > "${tmp_json}" 2>/dev/null && jq empty "${tmp_json}" 2>/dev/null; then
        mv -f "${tmp_json}" "${cfg_file}"
        if [[ "${reload_flag}" == "no-reload" ]]; then
            mark_panel_dirty "${panel_name}"
        else
            reload_panel_service "${panel_name}"
        fi
        append_sync_label "${panel_name}"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Synced outbound '${tag}' (127.0.0.1:${port}) -> ${panel_name}"
    else
        rm -f "${tmp_json}"
        [[ "${quiet_flag}" != "quiet" ]] && log_warn "Skipped ${panel_name} sync (invalid JSON structure)."
    fi
}

json_file_remove_outbound() {
    local cfg_file="$1"
    local tag="$2"
    local panel_name="$3"
    local reload_flag="${4:-reload}"
    local quiet_flag="${5:-verbose}"

    [[ ! -f "${cfg_file}" ]] && return 0
    command -v jq >/dev/null 2>&1 || return 0

    if ! jq -e --arg tag "${tag}" '(.outbounds // []) | any(.tag == $tag)' "${cfg_file}" >/dev/null 2>&1; then
        return 0
    fi

    backup_panel_file "${cfg_file}"
    local tmp_json
    tmp_json=$(mktemp)

    if jq --arg tag "${tag}" '
        .outbounds = ((.outbounds // []) | map(select(.tag != $tag)))
    ' "${cfg_file}" > "${tmp_json}" 2>/dev/null && jq empty "${tmp_json}" 2>/dev/null; then
        mv -f "${tmp_json}" "${cfg_file}"
        if [[ "${reload_flag}" == "no-reload" ]]; then
            mark_panel_dirty "${panel_name}"
        else
            reload_panel_service "${panel_name}"
        fi
        append_sync_label "${panel_name}"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Removed outbound '${tag}' from ${panel_name}"
    else
        rm -f "${tmp_json}"
    fi
}

json_file_remove_all_psiroute() {
    local cfg_file="$1"
    local panel_name="$2"
    local quiet_flag="${3:-verbose}"

    [[ ! -f "${cfg_file}" ]] && return 0
    command -v jq >/dev/null 2>&1 || return 0

    if ! jq -e '(.outbounds // []) | any((.tag // "") | startswith("PsiRoute-"))' "${cfg_file}" >/dev/null 2>&1; then
        return 0
    fi

    backup_panel_file "${cfg_file}"
    local tmp_json
    tmp_json=$(mktemp)

    if jq '
        .outbounds = ((.outbounds // []) | map(select(((.tag // "") | startswith("PsiRoute-")) | not)))
    ' "${cfg_file}" > "${tmp_json}" 2>/dev/null && jq empty "${tmp_json}" 2>/dev/null; then
        mv -f "${tmp_json}" "${cfg_file}"
        reload_panel_service "${panel_name}"
        append_sync_label "${panel_name}"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Removed all PsiRoute outbounds from ${panel_name}"
    else
        rm -f "${tmp_json}"
    fi
}

xui_upsert_outbound() {
    local tag="$1"
    local port="$2"
    local reload_flag="${3:-reload}"
    local quiet_flag="${4:-verbose}"

    [[ ! -f "${XUI_DB}" ]] && return 0
    if ! command -v sqlite3 >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
        [[ "${quiet_flag}" != "quiet" ]] && log_warn "Detected 3x-ui but 'sqlite3'/'jq' not installed; skipping auto-sync."
        return 0
    fi

    local current_tpl
    current_tpl=$(sqlite3 -cmd ".timeout 5000" "${XUI_DB}" "SELECT value FROM settings WHERE key='xrayTemplateConfig' LIMIT 1;" 2>/dev/null || true)
    [[ -z "${current_tpl}" ]] && return 0

    local updated_tpl
    updated_tpl=$(printf '%s' "${current_tpl}" | jq --arg tag "${tag}" --argjson port "${port}" '
        .outbounds = (
            ((.outbounds // []) | map(select(.tag != $tag))) +
            [{
                "tag": $tag,
                "protocol": "socks",
                "settings": {
                    "servers": [{
                        "address": "127.0.0.1",
                        "port": $port
                    }]
                }
            }]
        )
    ' 2>/dev/null || true)

    if [[ -z "${updated_tpl}" ]] || ! printf '%s' "${updated_tpl}" | jq empty 2>/dev/null; then
        [[ "${quiet_flag}" != "quiet" ]] && log_warn "Skipped 3x-ui sync (could not parse xrayTemplateConfig)."
        return 0
    fi

    backup_panel_file "${XUI_DB}"
    local sql_file
    sql_file=$(mktemp)
    local escaped_tpl="${updated_tpl//\'/\'\'}"
    printf "PRAGMA busy_timeout=5000;\nUPDATE settings SET value='%s' WHERE key='xrayTemplateConfig';\n" "${escaped_tpl}" > "${sql_file}"

    if sqlite3 "${XUI_DB}" < "${sql_file}" >/dev/null 2>&1; then
        rm -f "${sql_file}"
        if [[ "${reload_flag}" == "no-reload" ]]; then
            mark_panel_dirty "3x-ui"
        else
            reload_panel_service "3x-ui"
        fi
        append_sync_label "3x-ui"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Synced outbound '${tag}' (127.0.0.1:${port}) -> 3x-ui"
    else
        rm -f "${sql_file}"
        [[ "${quiet_flag}" != "quiet" ]] && log_warn "Failed to write outbound to 3x-ui database."
    fi
}

xui_remove_outbound() {
    local tag="$1"
    local reload_flag="${2:-reload}"
    local quiet_flag="${3:-verbose}"

    [[ ! -f "${XUI_DB}" ]] && return 0
    command -v sqlite3 >/dev/null 2>&1 || return 0
    command -v jq >/dev/null 2>&1 || return 0

    local current_tpl
    current_tpl=$(sqlite3 -cmd ".timeout 5000" "${XUI_DB}" "SELECT value FROM settings WHERE key='xrayTemplateConfig' LIMIT 1;" 2>/dev/null || true)
    [[ -z "${current_tpl}" ]] && return 0

    if ! printf '%s' "${current_tpl}" | jq -e --arg tag "${tag}" '(.outbounds // []) | any(.tag == $tag)' >/dev/null 2>&1; then
        return 0
    fi

    local updated_tpl
    updated_tpl=$(printf '%s' "${current_tpl}" | jq --arg tag "${tag}" '
        .outbounds = ((.outbounds // []) | map(select(.tag != $tag)))
    ' 2>/dev/null || true)

    if [[ -z "${updated_tpl}" ]] || ! printf '%s' "${updated_tpl}" | jq empty 2>/dev/null; then
        return 0
    fi

    backup_panel_file "${XUI_DB}"
    local sql_file
    sql_file=$(mktemp)
    local escaped_tpl="${updated_tpl//\'/\'\'}"
    printf "PRAGMA busy_timeout=5000;\nUPDATE settings SET value='%s' WHERE key='xrayTemplateConfig';\n" "${escaped_tpl}" > "${sql_file}"

    if sqlite3 "${XUI_DB}" < "${sql_file}" >/dev/null 2>&1; then
        rm -f "${sql_file}"
        if [[ "${reload_flag}" == "no-reload" ]]; then
            mark_panel_dirty "3x-ui"
        else
            reload_panel_service "3x-ui"
        fi
        append_sync_label "3x-ui"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Removed outbound '${tag}' from 3x-ui"
    else
        rm -f "${sql_file}"
    fi
}

xui_remove_all_psiroute() {
    local quiet_flag="${1:-verbose}"

    [[ ! -f "${XUI_DB}" ]] && return 0
    command -v sqlite3 >/dev/null 2>&1 || return 0
    command -v jq >/dev/null 2>&1 || return 0

    local current_tpl
    current_tpl=$(sqlite3 -cmd ".timeout 5000" "${XUI_DB}" "SELECT value FROM settings WHERE key='xrayTemplateConfig' LIMIT 1;" 2>/dev/null || true)
    [[ -z "${current_tpl}" ]] && return 0

    if ! printf '%s' "${current_tpl}" | jq -e '(.outbounds // []) | any((.tag // "") | startswith("PsiRoute-"))' >/dev/null 2>&1; then
        return 0
    fi

    local updated_tpl
    updated_tpl=$(printf '%s' "${current_tpl}" | jq '
        .outbounds = ((.outbounds // []) | map(select(((.tag // "") | startswith("PsiRoute-")) | not)))
    ' 2>/dev/null || true)

    if [[ -z "${updated_tpl}" ]] || ! printf '%s' "${updated_tpl}" | jq empty 2>/dev/null; then
        return 0
    fi

    backup_panel_file "${XUI_DB}"
    local sql_file
    sql_file=$(mktemp)
    local escaped_tpl="${updated_tpl//\'/\'\'}"
    printf "PRAGMA busy_timeout=5000;\nUPDATE settings SET value='%s' WHERE key='xrayTemplateConfig';\n" "${escaped_tpl}" > "${sql_file}"

    if sqlite3 "${XUI_DB}" < "${sql_file}" >/dev/null 2>&1; then
        rm -f "${sql_file}"
        reload_panel_service "3x-ui"
        append_sync_label "3x-ui"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Removed all PsiRoute outbounds from 3x-ui"
    else
        rm -f "${sql_file}"
    fi
}

panel_sync_upsert() {
    local code="$1"
    local port="$2"
    local reload_flag="${3:-reload}"
    local quiet_flag="${4:-verbose}"
    local tag="PsiRoute-${code}"

    LAST_PANEL_SYNC_LABEL="Standalone"
    xui_upsert_outbound "${tag}" "${port}" "${reload_flag}" "${quiet_flag}"
    json_file_upsert_outbound "${MARZBAN_CFG}" "${tag}" "${port}" "Marzban" "${reload_flag}" "${quiet_flag}"
    json_file_upsert_outbound "${PASARGUARD_CFG}" "${tag}" "${port}" "PasarGuard" "${reload_flag}" "${quiet_flag}"
    json_file_upsert_outbound "${MARZNESHIN_CFG}" "${tag}" "${port}" "Marzneshin" "${reload_flag}" "${quiet_flag}"
}

panel_sync_remove() {
    local code="$1"
    local reload_flag="${2:-reload}"
    local quiet_flag="${3:-verbose}"
    local tag="PsiRoute-${code}"

    LAST_PANEL_SYNC_LABEL="Standalone"
    xui_remove_outbound "${tag}" "${reload_flag}" "${quiet_flag}"
    json_file_remove_outbound "${MARZBAN_CFG}" "${tag}" "Marzban" "${reload_flag}" "${quiet_flag}"
    json_file_remove_outbound "${PASARGUARD_CFG}" "${tag}" "PasarGuard" "${reload_flag}" "${quiet_flag}"
    json_file_remove_outbound "${MARZNESHIN_CFG}" "${tag}" "Marzneshin" "${reload_flag}" "${quiet_flag}"
}

panel_sync_remove_all() {
    local quiet_flag="${1:-verbose}"
    LAST_PANEL_SYNC_LABEL="Standalone"
    xui_remove_all_psiroute "${quiet_flag}"
    json_file_remove_all_psiroute "${MARZBAN_CFG}" "Marzban" "${quiet_flag}"
    json_file_remove_all_psiroute "${PASARGUARD_CFG}" "PasarGuard" "${quiet_flag}"
    json_file_remove_all_psiroute "${MARZNESHIN_CFG}" "Marzneshin" "${quiet_flag}"
}
