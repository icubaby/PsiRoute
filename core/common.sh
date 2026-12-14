#!/usr/bin/env bash

export PSIROUTE_VERSION="1.0.0"
export PSIROUTE_DIR="${PSIROUTE_DIR:-/opt/psiroute}"
export PSIROUTE_CONF_DIR="/etc/psiroute"
export PSIROUTE_STATE_DIR="/var/lib/psiroute"
export PSIROUTE_LOG_DIR="/var/log/psiroute"
export PSIROUTE_BIN="${PSIROUTE_DIR}/bin/psiphon-core"
export PSIROUTE_BIN_URL="https://raw.githubusercontent.com/Psiphon-Labs/psiphon-tunnel-core-binaries/master/linux/psiphon-tunnel-core-x86_64"
export PSIROUTE_LOCATIONS_DB="${PSIROUTE_CONF_DIR}/locations.db"

export DEFAULT_PORT_START=42101
export PORT_MIN=40000
export PORT_MAX=60000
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
    echo -e "  ${C4}╰──────────────────────────────────────────────────────────────────────╯${NC}"
}

print_section_header() {
    local title="$1"
    echo -e "\n  ${C4}╭─${NC} ${BOLD}${C6}${title}${NC}"
    echo -e "  ${C4}╰──────────────────────────────────────────────────────────────────────${NC}\n"
}

pause_prompt() {
    echo ""
    read -rp "$(echo -e "  ${GRAY}Press ${C6}[Enter]${GRAY} to return to menu...${NC}")" _
}

log_info()  { echo -e "  ${C1}[INFO]${NC} ${C6}$*${NC}"; }
log_ok()    { echo -e "  ${BGREEN}[OK]${NC}   ${C6}$*${NC}"; }
log_warn()  { echo -e "  ${YELLOW}[WARN]${NC} ${C6}$*${NC}"; }
log_err()   { echo -e "  ${BRED}[ERR]${NC}  ${RED}$*${NC}"; }

get_running_node_ids() {
    systemctl list-units --type=service --state=running 'psiroute@*.service' --no-legend 2>/dev/null \
        | grep -oE '@[0-9]+' | tr -d '@' | tr '\n' ' '
}

get_total_psiroute_usage() {
    local all_pids
    all_pids=$(cat "${PSIROUTE_STATE_DIR}"/pid_*.pid 2>/dev/null | tr '\n' ',' | sed 's/,$//')
    if [[ -z "${all_pids}" ]]; then
        echo "0.0% / 0.0M"
        return 0
    fi
    local res
    res=$(ps -p "${all_pids}" -o %cpu=,rss= 2>/dev/null | awk '{c+=$1; r+=$2} END {if (NR>0) printf "%.1f%% / %.1fM", c, r/1024; else print "0.0% / 0.0M"}')
    echo "${res:-0.0% / 0.0M}"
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
    if ss -tuln 2>/dev/null | grep -q ":${port} "; then
        log_err "Port ${port} is already in use on this server."
        return 1
    fi
    if [[ -f "${PSIROUTE_LOCATIONS_DB}" ]] && awk -F'|' -v p="${port}" '$4 == p {found=1} END {exit !found}' "${PSIROUTE_LOCATIONS_DB}"; then
        log_err "Port ${port} is already assigned to another PsiRoute location."
        return 1
    fi
    if [[ -f "/etc/hideroute/locations.db" ]] && awk -F'|' -v p="${port}" '$6 == p {found=1} END {exit !found}' "/etc/hideroute/locations.db"; then
        log_err "Port ${port} is already used by HideRoute on this server."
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
