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
            elif systemctl is-active --quiet 3x-ui 2>/dev/null; then
                timeout 15 systemctl --no-ask-password restart 3x-ui </dev/null >/dev/null 2>&1 || true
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

    backup_panel_file "${cfg_file}"
    if python3 - "${cfg_file}" "${tag}" "${port}" <<'PY' >/dev/null 2>&1
import json, sys, tempfile
from pathlib import Path

cfg_path = Path(sys.argv[1])
tag = sys.argv[2]
port = int(sys.argv[3])
data = json.loads(cfg_path.read_text(encoding="utf-8"))
outbounds = [o for o in (data.get("outbounds") or []) if not (isinstance(o, dict) and o.get("tag") == tag)]
outbounds.append({
    "tag": tag,
    "protocol": "socks",
    "settings": {"servers": [{"address": "127.0.0.1", "port": port, "users": []}]},
})
data["outbounds"] = outbounds
rendered = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
tmp = Path(tempfile.mktemp(dir=str(cfg_path.parent)))
tmp.write_text(rendered, encoding="utf-8")
tmp.replace(cfg_path)
PY
    then
        if [[ "${reload_flag}" == "no-reload" ]]; then
            mark_panel_dirty "${panel_name}"
        else
            reload_panel_service "${panel_name}"
        fi
        append_sync_label "${panel_name}"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Synced outbound '${tag}' (127.0.0.1:${port}) -> ${panel_name}"
    else
        [[ "${quiet_flag}" != "quiet" ]] && log_warn "Skipped ${panel_name} sync (could not update JSON)."
    fi
}

json_file_remove_outbound() {
    local cfg_file="$1"
    local tag="$2"
    local panel_name="$3"
    local reload_flag="${4:-reload}"
    local quiet_flag="${5:-verbose}"

    [[ ! -f "${cfg_file}" ]] && return 0

    local rc=0
    python3 - "${cfg_file}" "${tag}" <<'PY' >/dev/null 2>&1 || rc=$?
import json, sys, tempfile
from pathlib import Path

cfg_path = Path(sys.argv[1])
tag = sys.argv[2]
data = json.loads(cfg_path.read_text(encoding="utf-8"))
orig = data.get("outbounds") or []
filtered = [o for o in orig if not (isinstance(o, dict) and o.get("tag") == tag)]
if len(filtered) == len(orig):
    sys.exit(2)
data["outbounds"] = filtered
rendered = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
tmp = Path(tempfile.mktemp(dir=str(cfg_path.parent)))
tmp.write_text(rendered, encoding="utf-8")
tmp.replace(cfg_path)
PY
    if (( rc == 0 )); then
        if [[ "${reload_flag}" == "no-reload" ]]; then
            mark_panel_dirty "${panel_name}"
        else
            reload_panel_service "${panel_name}"
        fi
        append_sync_label "${panel_name}"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Removed outbound '${tag}' from ${panel_name}"
    fi
}

json_file_remove_all_psiroute() {
    local cfg_file="$1"
    local panel_name="$2"
    local quiet_flag="${3:-verbose}"

    [[ ! -f "${cfg_file}" ]] && return 0

    local rc=0
    python3 - "${cfg_file}" <<'PY' >/dev/null 2>&1 || rc=$?
import json, sys, tempfile
from pathlib import Path

cfg_path = Path(sys.argv[1])
data = json.loads(cfg_path.read_text(encoding="utf-8"))
orig = data.get("outbounds") or []
filtered = [o for o in orig if not (isinstance(o, dict) and str(o.get("tag", "")).startswith("PsiRoute-"))]
if len(filtered) == len(orig):
    sys.exit(2)
data["outbounds"] = filtered
rendered = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
tmp = Path(tempfile.mktemp(dir=str(cfg_path.parent)))
tmp.write_text(rendered, encoding="utf-8")
tmp.replace(cfg_path)
PY
    if (( rc == 0 )); then
        reload_panel_service "${panel_name}"
        append_sync_label "${panel_name}"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Removed all PsiRoute outbounds from ${panel_name}"
    fi
}

xui_upsert_outbound() {
    local tag="$1"
    local port="$2"
    local reload_flag="${3:-reload}"
    local quiet_flag="${4:-verbose}"

    [[ ! -f "${XUI_DB}" ]] && return 0

    backup_panel_file "${XUI_DB}"
    if python3 - "${XUI_DB}" "${tag}" "${port}" <<'PY' >/dev/null 2>&1
import json, sqlite3, sys

db_path, tag, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
conn = sqlite3.connect(db_path, timeout=15.0)
try:
    conn.execute("PRAGMA busy_timeout=15000")
    row = conn.execute("SELECT value FROM settings WHERE key='xrayTemplateConfig' LIMIT 1").fetchone()
    if not row or not row[0]:
        sys.exit(1)
    data = json.loads(row[0])
    outbounds = [o for o in (data.get("outbounds") or []) if not (isinstance(o, dict) and o.get("tag") == tag)]
    outbounds.append({
        "tag": tag,
        "protocol": "socks",
        "settings": {"servers": [{"address": "127.0.0.1", "port": port, "users": []}]},
    })
    data["outbounds"] = outbounds
    updated = json.dumps(data, indent=2, ensure_ascii=False)
    conn.execute("UPDATE settings SET value=? WHERE key='xrayTemplateConfig'", (updated,))
    conn.commit()
    try:
        conn.execute("PRAGMA wal_checkpoint(PASSIVE)")
    except Exception:
        pass
finally:
    conn.close()
PY
    then
        if [[ "${reload_flag}" == "no-reload" ]]; then
            mark_panel_dirty "3x-ui"
        else
            reload_panel_service "3x-ui"
        fi
        append_sync_label "3x-ui"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Synced outbound '${tag}' (127.0.0.1:${port}) -> 3x-ui"
    else
        [[ "${quiet_flag}" != "quiet" ]] && log_warn "Failed to write outbound to 3x-ui database."
    fi
}

xui_remove_outbound() {
    local tag="$1"
    local reload_flag="${2:-reload}"
    local quiet_flag="${3:-verbose}"

    [[ ! -f "${XUI_DB}" ]] && return 0

    local rc=0
    python3 - "${XUI_DB}" "${tag}" <<'PY' >/dev/null 2>&1 || rc=$?
import json, sqlite3, sys

db_path, tag = sys.argv[1], sys.argv[2]
conn = sqlite3.connect(db_path, timeout=15.0)
try:
    conn.execute("PRAGMA busy_timeout=15000")
    row = conn.execute("SELECT value FROM settings WHERE key='xrayTemplateConfig' LIMIT 1").fetchone()
    if not row or not row[0]:
        sys.exit(2)
    data = json.loads(row[0])
    orig = data.get("outbounds") or []
    filtered = [o for o in orig if not (isinstance(o, dict) and o.get("tag") == tag)]
    if len(filtered) == len(orig):
        sys.exit(2)
    data["outbounds"] = filtered
    updated = json.dumps(data, indent=2, ensure_ascii=False)
    conn.execute("UPDATE settings SET value=? WHERE key='xrayTemplateConfig'", (updated,))
    conn.commit()
    try:
        conn.execute("PRAGMA wal_checkpoint(PASSIVE)")
    except Exception:
        pass
finally:
    conn.close()
PY
    if (( rc == 0 )); then
        if [[ "${reload_flag}" == "no-reload" ]]; then
            mark_panel_dirty "3x-ui"
        else
            reload_panel_service "3x-ui"
        fi
        append_sync_label "3x-ui"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Removed outbound '${tag}' from 3x-ui"
    fi
}

xui_remove_all_psiroute() {
    local quiet_flag="${1:-verbose}"

    [[ ! -f "${XUI_DB}" ]] && return 0

    local rc=0
    python3 - "${XUI_DB}" <<'PY' >/dev/null 2>&1 || rc=$?
import json, sqlite3, sys

db_path = sys.argv[1]
conn = sqlite3.connect(db_path, timeout=15.0)
try:
    conn.execute("PRAGMA busy_timeout=15000")
    row = conn.execute("SELECT value FROM settings WHERE key='xrayTemplateConfig' LIMIT 1").fetchone()
    if not row or not row[0]:
        sys.exit(2)
    data = json.loads(row[0])
    orig = data.get("outbounds") or []
    filtered = [o for o in orig if not (isinstance(o, dict) and str(o.get("tag", "")).startswith("PsiRoute-"))]
    if len(filtered) == len(orig):
        sys.exit(2)
    data["outbounds"] = filtered
    updated = json.dumps(data, indent=2, ensure_ascii=False)
    conn.execute("UPDATE settings SET value=? WHERE key='xrayTemplateConfig'", (updated,))
    conn.commit()
    try:
        conn.execute("PRAGMA wal_checkpoint(PASSIVE)")
    except Exception:
        pass
finally:
    conn.close()
PY
    if (( rc == 0 )); then
        reload_panel_service "3x-ui"
        append_sync_label "3x-ui"
        [[ "${quiet_flag}" != "quiet" ]] && log_ok "Removed all PsiRoute outbounds from 3x-ui"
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
