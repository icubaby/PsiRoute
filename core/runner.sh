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
LOG_FILE="${PSIROUTE_LOG_DIR}/loc_${LOC_ID}.log"

cleanup_node() {
    if [[ -f "${PID_FILE}" ]]; then
        local pid
        pid=$(cat "${PID_FILE}" 2>/dev/null || true)
        if [[ -n "${pid}" ]] && kill -0 "${pid}" 2>/dev/null; then
            kill "${pid}" 2>/dev/null || true
            sleep 0.3
            kill -9 "${pid}" 2>/dev/null || true
        fi
        rm -f "${PID_FILE}"
    fi
}

write_psiphon_config() {
    local code="$1"
    local port="$2"
    cat > "${CFG_FILE}" <<EOF
{
  "PropagationChannelId": "FFFFFFFFFFFFFFFF",
  "SponsorId": "FFFFFFFFFFFFFFFF",
  "RemoteServerListUrl": "https://s3.amazonaws.com//psiphon/web/mjr4-p23r-puwl/server_list_compressed",
  "RemoteServerListSignaturePublicKey": "MIICIDANBgkqhkiG9w0BAQEFAAOCAg0AMIICCAKCAgEAt7Ls+/39r+T6zNW7GiVpJfzq/xvL9SBH5rIFnk0RXYEYavax3WS6HOD35eTAqn8AniOwiH+DOkvgSKF2caqk/y1dfq47Pdymtwzp9ikpB1C5OfAysXzBiwVJlCdajBKvBZDerV1cMvRzCKvKwRmvDmHgphQQ7WfXIGbRbmmk6opMBh3roE42KcotLFtqp0RRwLtcBRNtCdsrVsjiI1Lqz/lH+T61sGjSjQ3CHMuZYSQJZo/KrvzgQXpkaCTdbObxHqb6/+i1qaVOfEsvjoiyzTxJADvSytVtcTjijhPEV6XskJVHE1Zgl+7rATr/pDQkw6DPCNBS1+Y6fy7GstZALQXwEDN/qhQI9kWkHijT8ns+i1vGg00Mk/6J75arLhqcodWsdeG/M/moWgqQAnlZAGVtJI1OgeF5fsPpXu4kctOfuZlGjVZXQNW34aOzm8r8S0eVZitPlbhcPiR4gT/aSMz/wd8lZlzZYsje/Jr8u/YtlwjjreZrGRmG8KMOzukV3lLmMppXFMvl4bxv6YFEmIuTsOhbLTwFgh7KYNjodLj/LsqRVfwz31PgWQFTEPICV7GCvgVlPRxnofqKSjgTWI4mxDhBpVcATvaoBl1L/6WLbFvBsoAUBItWwctO2xalKxF5szhGm8lccoc5MZr8kfE0uxMgsxz4er68iCID+rsCAQM=",
  "RemoteServerListDownloadFilename": "remote_server_list",
  "DataRootDirectory": "${DATA_DIR}",
  "EgressRegion": "${code}",
  "ListenInterface": "127.0.0.1",
  "LocalSocksProxyPort": ${port},
  "DisableLocalSocksProxy": false,
  "DisableLocalHTTPProxy": true,
  "UseIndistinguishableTLS": true,
  "EstablishTunnelTimeoutSeconds": 30,
  "ConnectionWorkerPoolSize": 4,
  "TunnelPoolSize": 1,
  "EmitDiagnosticNotices": false
}
EOF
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

    cleanup_node
    mkdir -p "${DATA_DIR}"
    write_psiphon_config "${code}" "${port}"

    echo "[$(date)] Starting PsiRoute #${LOC_ID} (${code} - ${name}) on 127.0.0.1:${port}" > "${LOG_FILE}"

    GOGC=50 GOMAXPROCS=1 "${PSIROUTE_BIN}" -config "${CFG_FILE}" >> "${LOG_FILE}" 2>&1 &
    local core_pid=$!
    echo "${core_pid}" > "${PID_FILE}"

    wait "${core_pid}"
}

case "${ACTION}" in
    start)
        trap cleanup_node EXIT INT TERM
        start_node
        ;;
    stop)
        cleanup_node
        ;;
    *)
        exit 1
        ;;
esac
