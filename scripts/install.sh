#!/usr/bin/env bash

set -euo pipefail

RED='\033[38;5;167m'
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

echo -e "${C4}╭────────────────────────────────────────────────────╮${NC}"
echo -e "${C4}│${NC}       ${WHITE}Installing PsiRoute (pr) v1.0.0${NC}              ${C4}│${NC}"
echo -e "${C4}╰────────────────────────────────────────────────────╯${NC}"

echo -e "${C1}[1/4]${NC} Checking minimal dependencies..."
MISSING_PKGS=()
command -v curl >/dev/null 2>&1 || MISSING_PKGS+=(curl)
command -v tar >/dev/null 2>&1 || MISSING_PKGS+=(tar)
command -v ss >/dev/null 2>&1 || MISSING_PKGS+=(iproute2)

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

mkdir -p "${INSTALL_DIR}/bin" "${INSTALL_DIR}/core" "${INSTALL_DIR}/modules"

PSIPHON_BIN_URL="https://raw.githubusercontent.com/Psiphon-Labs/psiphon-tunnel-core-binaries/master/linux/psiphon-tunnel-core-x86_64"
if [[ ! -x "${INSTALL_DIR}/bin/psiphon-core" || "$(cat "${INSTALL_DIR}/bin/.core_engine" 2>/dev/null || true)" != "psiphon-tunnel-core-x86_64" ]]; then
    tmp_bin=$(mktemp)
    curl -fsSL "${PSIPHON_BIN_URL}" -o "${tmp_bin}"
    mv -f "${tmp_bin}" "${INSTALL_DIR}/bin/psiphon-core"
    chmod +x "${INSTALL_DIR}/bin/psiphon-core"
    echo "psiphon-tunnel-core-x86_64" > "${INSTALL_DIR}/bin/.core_engine"
fi

echo -e "${C1}[3/4]${NC} Deploying PsiRoute modules to ${INSTALL_DIR}..."
cp -f "${PROJECT_ROOT}/bin/pr" "${INSTALL_DIR}/bin/pr"
cp -f "${PROJECT_ROOT}/core/"*.sh "${INSTALL_DIR}/core/"
cp -f "${PROJECT_ROOT}/modules/"*.sh "${INSTALL_DIR}/modules/"
chmod +x "${INSTALL_DIR}/bin/pr" "${INSTALL_DIR}/core/"*.sh "${INSTALL_DIR}/modules/"*.sh

echo -e "${C1}[4/4]${NC} Registering global 'pr' command & auto-reconnect..."
ln -sf "${INSTALL_DIR}/bin/pr" /usr/local/bin/pr

export PSIROUTE_DIR="${INSTALL_DIR}"
source "${INSTALL_DIR}/core/common.sh"
source "${INSTALL_DIR}/modules/locations.sh"
source "${INSTALL_DIR}/modules/watchdog.sh"
source "${INSTALL_DIR}/core/service.sh"
init_dirs
sync_locations_db
install_systemd_template
ensure_watchdog_running

echo ""
echo -e "${C4}╭────────────────────────────────────────────────────╮${NC}"
echo -e "${C4}│${NC}  ${WHITE}PsiRoute installed successfully!${NC}                  ${C4}│${NC}"
echo -e "${C4}│${NC}  Run ${C1}pr${NC} anytime to launch the interactive panel.   ${C4}│${NC}"
echo -e "${C4}╰────────────────────────────────────────────────────╯${NC}"
