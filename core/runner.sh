#!/usr/bin/env bash

set -u

CORE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${CORE_DIR}/.." && pwd)"
source "${CORE_DIR}/common.sh"
source "${ROOT_DIR}/modules/locations.sh"

init_dirs

ACTION="${1:-}"
LOC_ID="${2:-}"

if [[ -z "${ACTION}" || -z "${LOC_ID}" ]]; then
    exit 1
fi

PID_FILE="${PSIROUTE_STATE_DIR}/pid_${LOC_ID}.pid"
DATA_DIR="${PSIROUTE_STATE_DIR}/data_${LOC_ID}"
CFG_FILE="${PSIROUTE_STATE_DIR}/config_${LOC_ID}.json"
PIN_FILE="${PSIROUTE_STATE_DIR}/pin_${LOC_ID}.entry"
LOG_FILE="${PSIROUTE_LOG_DIR}/loc_${LOC_ID}.log"

write_psiphon_config() {
    local code="$1"
    local port="$2"
    local http_port=$((port + HTTP_PORT_OFFSET))
    local pinned_entry=""
    if [[ -s "${PIN_FILE}" ]]; then
        pinned_entry=$(tr -d '[:space:]' < "${PIN_FILE}" 2>/dev/null || true)
        if ! [[ "${pinned_entry}" =~ ^[0-9a-fA-F]{64,}$ ]]; then
            pinned_entry=""
            rm -f "${PIN_FILE}"
        fi
    fi

    if [[ -n "${pinned_entry}" ]]; then
        cat > "${CFG_FILE}" <<EOF
{
  "PropagationChannelId": "FFFFFFFFFFFFFFFF",
  "SponsorId": "FFFFFFFFFFFFFFFF",
  "TargetServerEntry": "${pinned_entry}",
  "LocalSocksProxyPort": ${port},
  "LocalHttpProxyPort": ${http_port},
  "UseIndistinguishableTLS": true
}
EOF
    else
        cat > "${CFG_FILE}" <<EOF
{
  "PropagationChannelId": "FFFFFFFFFFFFFFFF",
  "SponsorId": "FFFFFFFFFFFFFFFF",
  "RemoteServerListUrl": "https://s3.amazonaws.com//psiphon/web/mjr4-p23r-puwl/server_list_compressed",
  "RemoteServerListSignaturePublicKey": "MIICIDANBgkqhkiG9w0BAQEFAAOCAg0AMIICCAKCAgEAt7Ls+/39r+T6zNW7GiVpJfzq/xvL9SBH5rIFnk0RXYEYavax3WS6HOD35eTAqn8AniOwiH+DOkvgSKF2caqk/y1dfq47Pdymtwzp9ikpB1C5OfAysXzBiwVJlCdajBKvBZDerV1cMvRzCKvKwRmvDmHgphQQ7WfXIGbRbmmk6opMBh3roE42KcotLFtqp0RRwLtcBRNtCdsrVsjiI1Lqz/lH+T61sGjSjQ3CHMuZYSQJZo/KrvzgQXpkaCTdbObxHqb6/+i1qaVOfEsvjoiyzTxJADvSytVtcTjijhPEV6XskJVHE1Zgl+7rATr/pDQkw6DPCNBS1+Y6fy7GstZALQXwEDN/qhQI9kWkHijT8ns+i1vGg00Mk/6J75arLhqcodWsdeG/M/moWgqQAnlZAGVtJI1OgeF5fsPpXu4kctOfuZlGjVZXQNW34aOzm8r8S0eVZitPlbhcPiR4gT/aSMz/wd8lZlzZYsje/Jr8u/YtlwjjreZrGRmG8KMOzukV3lLmMppXFMvl4bxv6YFEmIuTsOhbLTwFgh7KYNjodLj/LsqRVfwz31PgWQFTEPICV7GCvgVlPRxnofqKSjgTWI4mxDhBpVcATvaoBl1L/6WLbFvBsoAUBItWwctO2xalKxF5szhGm8lccoc5MZr8kfE0uxMgsxz4er68iCID+rsCAQM=",
  "RemoteServerListDownloadFilename": "remote_server_list",
  "EgressRegion": "${code}",
  "LocalSocksProxyPort": ${port},
  "LocalHttpProxyPort": ${http_port},
  "UseIndistinguishableTLS": true,
  "ConnectionWorkerPoolSize": 2,
  "ConnectionWorkerPoolMaxSize": 2
}
EOF
    fi
}

seed_cached_server_list() {
    if [[ ! -f "${DATA_DIR}/remote_server_list" ]]; then
        local cached
        cached=$(find "${PSIROUTE_STATE_DIR}" -maxdepth 3 -type f -name 'remote_server_list' 2>/dev/null | head -n 1 || true)
        if [[ -n "${cached}" && -f "${cached}" ]]; then
            cp -f "${cached}" "${DATA_DIR}/remote_server_list" 2>/dev/null || true
        fi
    fi
}

start_node() {
    local loc_line
    loc_line=$(get_location_by_id "${LOC_ID}")
    if [[ -z "${loc_line}" ]]; then
        echo "[$(date)] ERROR: Location ID ${LOC_ID} not found." >> "${LOG_FILE}"
        exit 1
    fi

    IFS='|' read -r _ code name port <<< "${loc_line}"

    if [[ ! -x "${PSIROUTE_BIN}" ]]; then
        echo "[$(date)] ERROR: Psiphon core binary not found at ${PSIROUTE_BIN}." >> "${LOG_FILE}"
        exit 1
    fi

    if grep -qa 'UPX!' "${PSIROUTE_BIN}" 2>/dev/null; then
        (
            flock -w 30 9 2>/dev/null || true
            unpack_psiphon_binary "${PSIROUTE_BIN}"
            if ! grep -qa 'UPX!' "${PSIROUTE_BIN}" 2>/dev/null; then
                echo "psiphon-tunnel-core-x86_64-unpacked" > "${PSIROUTE_DIR}/bin/.core_engine" 2>/dev/null || true
            fi
        ) 9>/run/psiroute_unpack.lock 2>/dev/null || true
    fi

    mkdir -p "${DATA_DIR}"
    seed_cached_server_list
    write_psiphon_config "${code}" "${port}"

    local mode_tag=""
    [[ -s "${PIN_FILE}" ]] && mode_tag=" [pinned]"
    echo "[$(date)] Starting PsiRoute #${LOC_ID} (${code} - ${name})${mode_tag} on 127.0.0.1:${port}" > "${LOG_FILE}"
    echo "$$" > "${PID_FILE}"

    exec env GOMAXPROCS=1 GOGC=50 "${PSIROUTE_BIN}" -config "${CFG_FILE}" -dataRootDirectory "${DATA_DIR}" >> "${LOG_FILE}" 2>&1
}

case "${ACTION}" in
    start)
        start_node
        ;;
    stop)
        rm -f "${PID_FILE}"
        ;;
    *)
        exit 1
        ;;
esac
