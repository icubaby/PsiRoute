#!/usr/bin/env bash

export PSIROUTE_VERSION="2.2.3"
export PSIROUTE_DIR="${PSIROUTE_DIR:-/opt/psiroute}"
export PSIROUTE_CONF_DIR="/etc/psiroute"
export PSIROUTE_STATE_DIR="/var/lib/psiroute"
export PSIROUTE_LOG_DIR="/var/log/psiroute"
export PSIROUTE_BIN="${PSIROUTE_DIR}/bin/psiphon-core"
export PSIROUTE_BIN_URL="https://raw.githubusercontent.com/Psiphon-Labs/psiphon-tunnel-core-binaries/master/linux/psiphon-tunnel-core-x86_64"
export PSIROUTE_LOCATIONS_DB="${PSIROUTE_CONF_DIR}/locations.db"

export DEFAULT_PORT_START=42101
export PORT_MIN=40000
export PORT_MAX=59000
export HTTP_PORT_OFFSET=1000
export WATCHDOG_INTERVAL=90

RED='\033[38;5;167m'
BRED='\033[1;38;5;203m'
DRED='\033[1;38;5;131m'
GREEN='\033[38;5;108m'
BGREEN='\033[1;38;5;114m'
TEAL='\033[1;38;5;115m'
YELLOW='\033[1;38;5;221m'
AMBER='\033[1;38;5;216m'
WHITE='\033[1;37m'
GRAY='\033[0;90m'
C1='\033[38;5;174m'
C2='\033[38;5;131m'
C3='\033[38;5;167m'
C4='\033[38;5;95m'
C5='\033[38;5;181m'
C6='\033[38;5;224m'
BOLD='\033[1m'
NC='\033[0m'

require_root() {
    if [[ "${EUID}" -ne 0 ]]; then
        echo -e "  ${BRED}[ERR]${NC}  Please run PsiRoute as root (${C1}sudo pr${NC})."
        exit 1
    fi
}

init_dirs() {
    mkdir -p "${PSIROUTE_CONF_DIR}" "${PSIROUTE_STATE_DIR}" "${PSIROUTE_LOG_DIR}"
}

print_banner() {
    clear
    echo ""
    echo -e "  ${C4}╭──────────────────────────────────────────────────────────────────────╮${NC}"
    printf "  ${C4}│${NC}  ${BOLD}${C6}%-17s${NC}  ${C4}│${NC}  ${C1}%-33s${NC}  ${C4}│${NC}  ${C2}%-7s${NC} ${C4}│${NC}\n" \
        "P S I R O U T E" "Multi-Location Psiphon SOCKS5" "v${PSIROUTE_VERSION}"
    if declare -F get_web_panel_url >/dev/null 2>&1; then
        local w_url
        w_url=$(get_web_panel_url 2>/dev/null || true)
        echo -e "  ${C4}├──────────────────────────────────────────────────────────────────────┤${NC}"
        if [[ -n "${w_url}" ]] && systemctl is-active --quiet psiroute-web.service 2>/dev/null; then
            printf "  ${C4}│${NC}  ${C1}Web Panel :${NC}  ${TEAL}%-54s${NC} ${C4}│${NC}\n" "${w_url:0:54}"
        else
            printf "  ${C4}│${NC}  ${C1}Web Panel :${NC}  ${GRAY}%-54s${NC} ${C4}│${NC}\n" "OFF (Enable from [8] Web Panel)"
        fi
    fi
    echo -e "  ${C4}╰──────────────────────────────────────────────────────────────────────╯${NC}"
}

print_section_header() {
    local title="$1"
    echo -e "\n  ${C4}╭─${NC} ${BOLD}${C6}${title}${NC}"
    echo -e "  ${C4}╰──────────────────────────────────────────────────────────────────────${NC}\n"
}

pause_prompt() {
    echo ""
    [[ -t 0 ]] || exit 0
    read -rp "$(echo -e "  ${GRAY}Press ${C6}[Enter]${GRAY} to return to menu...${NC}")" _ || exit 0
}

log_info()  { echo -e "  ${C1}[INFO]${NC} ${C6}$*${NC}"; }
log_ok()    { echo -e "  ${BGREEN}[OK]${NC}   ${C6}$*${NC}"; }
log_warn()  { echo -e "  ${YELLOW}[WARN]${NC} ${C6}$*${NC}"; }
log_err()   { echo -e "  ${BRED}[ERR]${NC}  ${RED}$*${NC}"; }

get_running_node_ids() {
    systemctl list-units --type=service --state=running 'psiroute@*.service' --no-legend 2>/dev/null \
        | awk '{if (match($1, /@[0-9]+/)) printf "%s ", substr($1, RSTART+1, RLENGTH-1)}'
}

get_node_pid() {
    local id="$1"
    local pid=""
    pid=$(systemctl show -p MainPID --value "psiroute@${id}.service" 2>/dev/null || true)
    if [[ -n "${pid}" && "${pid}" != "0" ]] && kill -0 "${pid}" 2>/dev/null; then
        echo "${pid}"
        return 0
    fi
    local pid_file="${PSIROUTE_STATE_DIR}/pid_${id}.pid"
    if [[ -f "${pid_file}" ]]; then
        pid=$(cat "${pid_file}" 2>/dev/null || true)
        if [[ -n "${pid}" ]] && kill -0 "${pid}" 2>/dev/null; then
            echo "${pid}"
            return 0
        fi
    fi
    return 1
}

get_pid_ram_kb() {
    local pid="$1"
    local kb=""
    if [[ -r "/proc/${pid}/smaps_rollup" ]]; then
        kb=$(awk '
            /^Pss_Anon:/      { anon=$2 }
            /^Private_Dirty:/ { dirty=$2 }
            /^Pss:/           { pss=$2 }
            END {
                if (anon+0 > 0) print anon+0
                else if (dirty+0 > 0) print dirty+0
                else if (pss+0 > 0) print pss+0
            }
        ' "/proc/${pid}/smaps_rollup" 2>/dev/null || true)
    fi
    if [[ "${kb}" =~ ^[0-9]+$ && "${kb}" -gt 0 ]]; then
        echo "${kb}"
        return 0
    fi
    ps -p "${pid}" -o rss= 2>/dev/null | awk '{print ($1+0)}'
}

get_node_cpu_ram() {
    local pid="$1"
    local cpu ram_kb
    cpu=$(ps -p "${pid}" -o %cpu= 2>/dev/null | awk '{printf "%.1f", $1+0}')
    ram_kb=$(get_pid_ram_kb "${pid}" 2>/dev/null || echo 0)
    awk -v c="${cpu:-0}" -v r="${ram_kb:-0}" 'BEGIN {printf "%.1f%% / %.1fM", c, r/1024}'
}

unpack_psiphon_binary() {
    local bin_path="${1:-${PSIROUTE_BIN}}"
    [[ ! -x "${bin_path}" ]] && return 0
    grep -qa 'UPX!' "${bin_path}" 2>/dev/null || return 0

    local try_unpack_with=""
    local bin_dir
    bin_dir="$(dirname "${bin_path}")"

    for try_unpack_with in upx upx-ucl; do
        if command -v "${try_unpack_with}" >/dev/null 2>&1; then
            local tmp_sys
            tmp_sys=$(mktemp "${bin_dir}/.psiphon-core.XXXXXX" 2>/dev/null || mktemp)
            cp -f "${bin_path}" "${tmp_sys}"
            "${try_unpack_with}" -d "${tmp_sys}" >/dev/null 2>&1 || true
            chmod 755 "${tmp_sys}"
            if ! grep -qa 'UPX!' "${tmp_sys}" 2>/dev/null \
               && "${tmp_sys}" -h 2>&1 | grep -q '\-config'; then
                mv -f "${tmp_sys}" "${bin_path}"
                return 0
            fi
            rm -f "${tmp_sys}"
        fi
    done

    local tmp_upx_dir
    tmp_upx_dir=$(mktemp -d)
    if curl -fsSL --max-time 25 "https://github.com/upx/upx/releases/download/v4.2.4/upx-4.2.4-amd64_linux.tar.xz" -o "${tmp_upx_dir}/upx.tar.xz" 2>/dev/null; then
        python3 - "${tmp_upx_dir}/upx.tar.xz" "${tmp_upx_dir}/upx" <<'PY' >/dev/null 2>&1 || true
import os, sys, tarfile
with tarfile.open(sys.argv[1], "r:xz") as tf:
    for m in tf.getmembers():
        if m.isfile() and os.path.basename(m.name) == "upx":
            with open(sys.argv[2], "wb") as out:
                out.write(tf.extractfile(m).read())
            os.chmod(sys.argv[2], 0o755)
            break
PY
        if [[ -x "${tmp_upx_dir}/upx" ]]; then
            local tmp_unpacked
            tmp_unpacked=$(mktemp "${bin_dir}/.psiphon-core.XXXXXX" 2>/dev/null || mktemp)
            cp -f "${bin_path}" "${tmp_unpacked}"
            "${tmp_upx_dir}/upx" -d "${tmp_unpacked}" >/dev/null 2>&1 || true
            chmod 755 "${tmp_unpacked}"
            if ! grep -qa 'UPX!' "${tmp_unpacked}" 2>/dev/null \
               && "${tmp_unpacked}" -h 2>&1 | grep -q '\-config'; then
                mv -f "${tmp_unpacked}" "${bin_path}"
            else
                rm -f "${tmp_unpacked}"
            fi
        fi
    fi
    rm -rf "${tmp_upx_dir}"
    return 0
}

get_total_psiroute_usage() {
    local running_ids
    running_ids=$(get_running_node_ids)
    if [[ -z "${running_ids// /}" ]]; then
        echo "0.0% / 0.0M"
        return 0
    fi
    local total_cpu=0 total_kb=0
    local id pid c r
    for id in ${running_ids}; do
        pid=$(get_node_pid "${id}" 2>/dev/null || true)
        [[ -z "${pid}" ]] && continue
        c=$(ps -p "${pid}" -o %cpu= 2>/dev/null | awk '{print $1+0}')
        r=$(get_pid_ram_kb "${pid}" 2>/dev/null || echo 0)
        total_cpu=$(awk -v a="${total_cpu}" -v b="${c:-0}" 'BEGIN {printf "%.2f", a+b}')
        total_kb=$((total_kb + ${r:-0}))
    done
    awk -v c="${total_cpu}" -v r="${total_kb}" 'BEGIN {printf "%.1f%% / %.1fM", c, r/1024}'
}

fetch_exit_ip() {
    local port="$1"
    local timeout_s="${2:-3}"
    local ip=""
    ip=$(curl -s --max-time "${timeout_s}" --socks5-hostname "127.0.0.1:${port}" https://api.ipify.org 2>/dev/null | tr -d '[:space:]' || true)
    if ! [[ "${ip}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ || "${ip}" =~ ^[0-9a-fA-F:]+$ ]]; then
        ip=$(curl -s --max-time "${timeout_s}" --socks5-hostname "127.0.0.1:${port}" https://icanhazip.com 2>/dev/null | tr -d '[:space:]' || true)
    fi
    if [[ "${ip}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ || "${ip}" =~ ^[0-9a-fA-F:]+$ ]]; then
        echo "${ip}"
        return 0
    fi
    return 1
}

fetch_geo_info() {
    local ip="$1"
    local max_len="${2:-32}"
    [[ -z "${ip}" ]] && { echo "-"; return 0; }
    local geo
    geo=$(curl -s --max-time 3 "http://ip-api.com/line/${ip}?fields=city,isp" 2>/dev/null \
        | awk 'NR==1{c=$0} NR==2{print c " / " $0}' | cut -c1-"${max_len}" || true)
    echo "${geo:--}"
}

measure_ping_ms() {
    local port="$1"
    local lat_s
    lat_s=$(LC_ALL=C curl -o /dev/null -s -w '%{time_starttransfer}' --max-time 4 --socks5-hostname "127.0.0.1:${port}" https://cp.cloudflare.com/generate_204 2>/dev/null || echo "0")
    LC_ALL=C awk -v t="${lat_s:-0}" 'BEGIN {if (t>0) printf "%.0fms", t*1000; else print "-"}'
}

find_free_probe_port() {
    local p=59100
    while (( p < 59700 )); do
        local h=$((p + 200))
        if ! ss -tuln 2>/dev/null | awk '{print $5}' | grep -qE ":(${p}|${h})$"; then
            echo "${p}"
            return 0
        fi
        ((p++))
    done
    echo "59150"
}

validate_port() {
    local port="$1"
    if ! [[ "${port}" =~ ^[0-9]+$ ]]; then
        log_err "Port must be a numeric value."
        return 1
    fi
    if (( port < PORT_MIN || port > PORT_MAX )); then
        log_err "Port must be between ${PORT_MIN} and ${PORT_MAX}."
        return 1
    fi
    local http_port=$((port + HTTP_PORT_OFFSET))
    if ss -tuln 2>/dev/null | awk '{print $5}' | grep -qE ":(${port}|${http_port})$"; then
        log_err "Port ${port} (or paired local port ${http_port}) is already in use on this server."
        return 1
    fi
    if [[ -f "${PSIROUTE_LOCATIONS_DB}" ]] && awk -F'|' -v p="${port}" -v h="${http_port}" -v off="${HTTP_PORT_OFFSET}" \
        '$4 == p || $4 == h || ($4 + off) == p || ($4 + off) == h {found=1} END {exit !found}' "${PSIROUTE_LOCATIONS_DB}"; then
        log_err "Port ${port} conflicts with another PsiRoute location."
        return 1
    fi
    if [[ -f "/etc/hideroute/locations.db" ]] && awk -F'|' -v p="${port}" -v h="${http_port}" \
        '$6 == p || $6 == h {found=1} END {exit !found}' "/etc/hideroute/locations.db"; then
        log_err "Port ${port} conflicts with an active HideRoute port on this server."
        return 1
    fi
    return 0
}

parse_id_list() {
    local input="$1"
    local normalized="${input//./,}"
    local result=()
    IFS=',' read -ra tokens <<< "${normalized}"
    for token in "${tokens[@]}"; do
        token="${token// /}"
        if [[ "${token}" =~ ^([0-9]+)-([0-9]+)$ ]]; then
            local start="${BASH_REMATCH[1]}"
            local end="${BASH_REMATCH[2]}"
            for ((i=start; i<=end; i++)); do
                result+=("${i}")
            done
        elif [[ "${token}" =~ ^[0-9]+$ ]]; then
            result+=("${token}")
        fi
    done
    echo "${result[@]}"
}
