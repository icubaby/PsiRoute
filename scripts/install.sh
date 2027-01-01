#!/usr/bin/env bash

set -euo pipefail

RED='\033[38;5;167m'
TEAL='\033[1;38;5;115m'
C1='\033[38;5;174m'
C4='\033[38;5;95m'
WHITE='\033[1;37m'
NC='\033[0m'

INSTALL_DIR="/opt/psiroute"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [[ "${EUID}" -ne 0 ]]; then
    echo -e "${RED}[ERROR]${NC} Run installer as root: sudo bash scripts/install.sh"
    exit 1
fi

echo -e "${C4}╭──────────────────────────────────────────────────────────────────────╮${NC}"
echo -e "${C4}│${NC}              ${WHITE}Installing PsiRoute (pr) v2.2.2${NC}                         ${C4}│${NC}"
echo -e "${C4}╰──────────────────────────────────────────────────────────────────────╯${NC}"

echo -e "${C1}[1/4]${NC} Checking minimal dependencies..."
MISSING_PKGS=()
command -v curl >/dev/null 2>&1 || MISSING_PKGS+=(curl)
command -v tar >/dev/null 2>&1 || MISSING_PKGS+=(tar)
command -v ss >/dev/null 2>&1 || MISSING_PKGS+=(iproute2)
command -v python3 >/dev/null 2>&1 || MISSING_PKGS+=(python3)

if [[ -f /etc/x-ui/x-ui.db || -f /var/lib/marzban/xray_config.json || -f /var/lib/pasarguard/xray_config.json || -f /var/lib/marzneshin/xray_config.json ]]; then
    command -v jq >/dev/null 2>&1 || MISSING_PKGS+=(jq)
fi
if [[ -f /etc/x-ui/x-ui.db ]]; then
    command -v sqlite3 >/dev/null 2>&1 || MISSING_PKGS+=(sqlite3)
fi

if (( ${#MISSING_PKGS[@]} > 0 )); then
    export DEBIAN_FRONTEND=noninteractive
    nice -n 19 ionice -c3 apt-get update -qq >/dev/null 2>&1 || true
    nice -n 19 ionice -c3 apt-get install -y -qq --no-install-recommends "${MISSING_PKGS[@]}" >/dev/null
fi

echo -e "${C1}[2/4]${NC} Installing official pure Psiphon tunnel core..."
ARCH="$(uname -m)"
if [[ "${ARCH}" != "x86_64" ]]; then
    echo -e "${RED}[ERROR]${NC} Official psiphon-tunnel-core binary requires x86_64 Linux (detected: ${ARCH})."
    exit 1
fi

mkdir -p "${INSTALL_DIR}/bin" "${INSTALL_DIR}/core" "${INSTALL_DIR}/modules" "${INSTALL_DIR}/web"

PSIPHON_BIN_URL="https://raw.githubusercontent.com/Psiphon-Labs/psiphon-tunnel-core-binaries/master/linux/psiphon-tunnel-core-x86_64"
CORE_ENGINE="$(cat "${INSTALL_DIR}/bin/.core_engine" 2>/dev/null || true)"
if [[ ! -x "${INSTALL_DIR}/bin/psiphon-core" ]] || [[ "${CORE_ENGINE}" != "psiphon-tunnel-core-x86_64" && "${CORE_ENGINE}" != "psiphon-tunnel-core-x86_64-unpacked" ]]; then
    tmp_bin=$(mktemp)
    curl -fsSL "${PSIPHON_BIN_URL}" -o "${tmp_bin}"
    mv -f "${tmp_bin}" "${INSTALL_DIR}/bin/psiphon-core"
    chmod +x "${INSTALL_DIR}/bin/psiphon-core"
    echo "psiphon-tunnel-core-x86_64" > "${INSTALL_DIR}/bin/.core_engine"
fi

echo -e "${C1}[3/4]${NC} Deploying PsiRoute modules & Web Panel to ${INSTALL_DIR}..."
cp -f "${PROJECT_ROOT}/bin/pr" "${INSTALL_DIR}/bin/pr"
cp -f "${PROJECT_ROOT}/core/"*.sh "${INSTALL_DIR}/core/"
[[ -f "${PROJECT_ROOT}/core/server_entries.py" ]] && cp -f "${PROJECT_ROOT}/core/server_entries.py" "${INSTALL_DIR}/core/server_entries.py"
cp -f "${PROJECT_ROOT}/modules/"*.sh "${INSTALL_DIR}/modules/"
cp -f "${PROJECT_ROOT}/web/"* "${INSTALL_DIR}/web/"
chmod +x "${INSTALL_DIR}/bin/pr" "${INSTALL_DIR}/core/"*.sh "${INSTALL_DIR}/modules/"*.sh "${INSTALL_DIR}/web/server.py"
[[ -f "${INSTALL_DIR}/core/server_entries.py" ]] && chmod +x "${INSTALL_DIR}/core/server_entries.py"

echo -e "${C1}[4/4]${NC} Registering 'pr', auto-reconnect & unique Web Panel..."
ln -sf "${INSTALL_DIR}/bin/pr" /usr/local/bin/pr

export PSIROUTE_DIR="${INSTALL_DIR}"
source "${INSTALL_DIR}/core/common.sh"
source "${INSTALL_DIR}/modules/locations.sh"
source "${INSTALL_DIR}/modules/watchdog.sh"
source "${INSTALL_DIR}/modules/web.sh"
source "${INSTALL_DIR}/core/service.sh"
init_dirs
unpack_psiphon_binary "${INSTALL_DIR}/bin/psiphon-core"
if ! grep -qa 'UPX!' "${INSTALL_DIR}/bin/psiphon-core" 2>/dev/null; then
    echo "psiphon-tunnel-core-x86_64-unpacked" > "${INSTALL_DIR}/bin/.core_engine"
fi
sync_locations_db
install_systemd_template
ensure_watchdog_running
ensure_web_panel_running

WEB_URL="$(get_web_panel_url)"

echo ""
echo -e "${C4}╭──────────────────────────────────────────────────────────────────────╮${NC}"
printf "${C4}│${NC}  ${WHITE}%-66s${NC}  ${C4}│${NC}\n" "PsiRoute v2.2.2 installed successfully!"
printf "${C4}│${NC}  ${C1}CLI Panel :${NC}  ${WHITE}%-54s${NC} ${C4}│${NC}\n" "Run 'pr' anytime to open the terminal panel"
printf "${C4}│${NC}  ${C1}Web Panel :${NC}  ${TEAL}%-54s${NC} ${C4}│${NC}\n" "${WEB_URL:0:54}"
echo -e "${C4}╰──────────────────────────────────────────────────────────────────────╯${NC}"
