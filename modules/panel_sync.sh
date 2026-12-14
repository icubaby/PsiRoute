#!/usr/bin/env bash

XUI_DB="/etc/x-ui/x-ui.db"
MARZBAN_CFG="/var/lib/marzban/xray_config.json"
PASARGUARD_CFG="/var/lib/pasarguard/xray_config.json"
MARZNESHIN_CFG="/var/lib/marzneshin/xray_config.json"

detect_installed_panels() {
    local found=()
    [[ -f "${XUI_DB}" ]] && found+=("3x-ui")
    [[ -f "${MARZBAN_CFG}" ]] && found+=("Marzban")
    [[ -f "${PASARGUARD_CFG}" ]] && found+=("PasarGuard")
    [[ -f "${MARZNESHIN_CFG}" ]] && found+=("Marzneshin")
    echo "${found[*]}"
}

reload_panel_service() {
    local panel="$1"
    case "${panel}" in
        3x-ui)
            timeout 15 systemctl --no-ask-password restart x-ui </dev/null >/dev/null 2>&1 || true
            ;;
        Marzban)
            if [[ -f /opt/marzban/docker-compose.yml ]]; then
                timeout 20 docker compose -f /opt/marzban/docker-compose.yml restart </dev/null >/dev/null 2>&1 || true
            else
                timeout 15 marzban restart </dev/null >/dev/null 2>&1 || true
            fi
            ;;
        PasarGuard)
            if [[ -f /opt/pasarguard/docker-compose.yml ]]; then
                timeout 20 docker compose -f /opt/pasarguard/docker-compose.yml restart </dev/null >/dev/null 2>&1 || true
            else
                timeout 15 pasarguard restart </dev/null >/dev/null 2>&1 || true
            fi
            ;;
        Marzneshin)
            if [[ -f /etc/opt/marzneshin/docker-compose.yml ]]; then
                timeout 20 docker compose -f /etc/opt/marzneshin/docker-compose.yml restart </dev/null >/dev/null 2>&1 || true
            else
                timeout 15 marzneshin restart </dev/null >/dev/null 2>&1 || true
            fi
            ;;
    esac
}

json_file_upsert_outbound() {
    local cfg_file="$1"
    local tag="$2"
    local port="$3"
    local panel_name="$4"

    [[ ! -f "${cfg_file}" ]] && return 0
    command -v jq >/dev/null 2>&1 || return 0

    cp -f "${cfg_file}" "${cfg_file}.psiroute.bak" 2>/dev/null || true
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
        reload_panel_service "${panel_name}"
        log_ok "Synced outbound '${tag}' (127.0.0.1:${port}) -> ${panel_name}"
    else
        rm -f "${tmp_json}"
        log_warn "Skipped ${panel_name} sync (invalid JSON structure)."
    fi
}

json_file_remove_outbound() {
    local cfg_file="$1"
    local tag="$2"
    local panel_name="$3"

    [[ ! -f "${cfg_file}" ]] && return 0
    command -v jq >/dev/null 2>&1 || return 0

    if ! jq -e --arg tag "${tag}" '(.outbounds // []) | any(.tag == $tag)' "${cfg_file}" >/dev/null 2>&1; then
        return 0
    fi

    cp -f "${cfg_file}" "${cfg_file}.psiroute.bak" 2>/dev/null || true
    local tmp_json
    tmp_json=$(mktemp)

    if jq --arg tag "${tag}" '
        .outbounds = ((.outbounds // []) | map(select(.tag != $tag)))
    ' "${cfg_file}" > "${tmp_json}" 2>/dev/null && jq empty "${tmp_json}" 2>/dev/null; then
        mv -f "${tmp_json}" "${cfg_file}"
        reload_panel_service "${panel_name}"
        log_ok "Removed outbound '${tag}' from ${panel_name}"
    else
        rm -f "${tmp_json}"
    fi
}

json_file_remove_all_psiroute() {
    local cfg_file="$1"
    local panel_name="$2"

    [[ ! -f "${cfg_file}" ]] && return 0
    command -v jq >/dev/null 2>&1 || return 0

    if ! jq -e '(.outbounds // []) | any((.tag // "") | startswith("PsiRoute-"))' "${cfg_file}" >/dev/null 2>&1; then
        return 0
    fi

    cp -f "${cfg_file}" "${cfg_file}.psiroute.bak" 2>/dev/null || true
    local tmp_json
    tmp_json=$(mktemp)

    if jq '
        .outbounds = ((.outbounds // []) | map(select(((.tag // "") | startswith("PsiRoute-")) | not)))
    ' "${cfg_file}" > "${tmp_json}" 2>/dev/null && jq empty "${tmp_json}" 2>/dev/null; then
        mv -f "${tmp_json}" "${cfg_file}"
        reload_panel_service "${panel_name}"
        log_ok "Removed all PsiRoute outbounds from ${panel_name}"
    else
        rm -f "${tmp_json}"
    fi
}

xui_upsert_outbound() {
    local tag="$1"
    local port="$2"

    [[ ! -f "${XUI_DB}" ]] && return 0
    command -v sqlite3 >/dev/null 2>&1 || return 0
    command -v jq >/dev/null 2>&1 || return 0

    local current_tpl
    current_tpl=$(sqlite3 "${XUI_DB}" "SELECT value FROM settings WHERE key='xrayTemplateConfig' LIMIT 1;" 2>/dev/null || true)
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
        log_warn "Skipped 3x-ui sync (could not parse xrayTemplateConfig)."
        return 0
    fi

    cp -f "${XUI_DB}" "${XUI_DB}.psiroute.bak" 2>/dev/null || true
    local sql_file
    sql_file=$(mktemp)
    local escaped_tpl="${updated_tpl//\'/\'\'}"
    printf "UPDATE settings SET value='%s' WHERE key='xrayTemplateConfig';\n" "${escaped_tpl}" > "${sql_file}"

    if sqlite3 "${XUI_DB}" < "${sql_file}" 2>/dev/null; then
        rm -f "${sql_file}"
        reload_panel_service "3x-ui"
        log_ok "Synced outbound '${tag}' (127.0.0.1:${port}) -> 3x-ui"
    else
        rm -f "${sql_file}"
        log_warn "Failed to write outbound to 3x-ui database."
    fi
}

xui_remove_outbound() {
    local tag="$1"

    [[ ! -f "${XUI_DB}" ]] && return 0
    command -v sqlite3 >/dev/null 2>&1 || return 0
    command -v jq >/dev/null 2>&1 || return 0

    local current_tpl
    current_tpl=$(sqlite3 "${XUI_DB}" "SELECT value FROM settings WHERE key='xrayTemplateConfig' LIMIT 1;" 2>/dev/null || true)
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

    cp -f "${XUI_DB}" "${XUI_DB}.psiroute.bak" 2>/dev/null || true
    local sql_file
    sql_file=$(mktemp)
    local escaped_tpl="${updated_tpl//\'/\'\'}"
    printf "UPDATE settings SET value='%s' WHERE key='xrayTemplateConfig';\n" "${escaped_tpl}" > "${sql_file}"

    if sqlite3 "${XUI_DB}" < "${sql_file}" 2>/dev/null; then
        rm -f "${sql_file}"
        reload_panel_service "3x-ui"
        log_ok "Removed outbound '${tag}' from 3x-ui"
    else
        rm -f "${sql_file}"
    fi
}

xui_remove_all_psiroute() {
    [[ ! -f "${XUI_DB}" ]] && return 0
    command -v sqlite3 >/dev/null 2>&1 || return 0
    command -v jq >/dev/null 2>&1 || return 0

    local current_tpl
    current_tpl=$(sqlite3 "${XUI_DB}" "SELECT value FROM settings WHERE key='xrayTemplateConfig' LIMIT 1;" 2>/dev/null || true)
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

    cp -f "${XUI_DB}" "${XUI_DB}.psiroute.bak" 2>/dev/null || true
    local sql_file
    sql_file=$(mktemp)
    local escaped_tpl="${updated_tpl//\'/\'\'}"
    printf "UPDATE settings SET value='%s' WHERE key='xrayTemplateConfig';\n" "${escaped_tpl}" > "${sql_file}"

    if sqlite3 "${XUI_DB}" < "${sql_file}" 2>/dev/null; then
        rm -f "${sql_file}"
        reload_panel_service "3x-ui"
        log_ok "Removed all PsiRoute outbounds from 3x-ui"
    else
        rm -f "${sql_file}"
    fi
}

panel_sync_upsert() {
    local code="$1"
    local port="$2"
    local tag="PsiRoute-${code}"

    xui_upsert_outbound "${tag}" "${port}"
    json_file_upsert_outbound "${MARZBAN_CFG}" "${tag}" "${port}" "Marzban"
    json_file_upsert_outbound "${PASARGUARD_CFG}" "${tag}" "${port}" "PasarGuard"
    json_file_upsert_outbound "${MARZNESHIN_CFG}" "${tag}" "${port}" "Marzneshin"
}

panel_sync_remove() {
    local code="$1"
    local tag="PsiRoute-${code}"

    xui_remove_outbound "${tag}"
    json_file_remove_outbound "${MARZBAN_CFG}" "${tag}" "Marzban"
    json_file_remove_outbound "${PASARGUARD_CFG}" "${tag}" "PasarGuard"
    json_file_remove_outbound "${MARZNESHIN_CFG}" "${tag}" "Marzneshin"
}

panel_sync_remove_all() {
    xui_remove_all_psiroute
    json_file_remove_all_psiroute "${MARZBAN_CFG}" "Marzban"
    json_file_remove_all_psiroute "${PASARGUARD_CFG}" "PasarGuard"
    json_file_remove_all_psiroute "${MARZNESHIN_CFG}" "Marzneshin"
}
