#!/usr/bin/env python3
import hmac
import json
import os
import random
import re
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

PSIROUTE_DIR = Path(os.environ.get("PSIROUTE_DIR", "/opt/psiroute"))
CONF_DIR = Path("/etc/psiroute")
STATE_DIR = Path("/var/lib/psiroute")
LOG_DIR = Path("/var/log/psiroute")
LOCATIONS_DB = CONF_DIR / "locations.db"
WEB_CONF = CONF_DIR / "web.conf"
PSIPHON_BIN = PSIROUTE_DIR / "bin" / "psiphon-core"
INDEX_HTML = PSIROUTE_DIR / "web" / "index.html"

GITHUB_URL = "https://github.com/icubaby/PsiRoute"
TELEGRAM_URL = "https://t.me/xdicubaby"
PORT_MIN = 40000
PORT_MAX = 59000
HTTP_PORT_OFFSET = 1000
AUTO_BEST_CANDIDATES = [1, 2, 3, 4, 5, 7, 8, 12]

PSIPHON_PUBLIC_KEY = (
    "MIICIDANBgkqhkiG9w0BAQEFAAOCAg0AMIICCAKCAgEAt7Ls+/39r+T6zNW7GiVpJfzq/"
    "xvL9SBH5rIFnk0RXYEYavax3WS6HOD35eTAqn8AniOwiH+DOkvgSKF2caqk/y1dfq47Pdym"
    "twzp9ikpB1C5OfAysXzBiwVJlCdajBKvBZDerV1cMvRzCKvKwRmvDmHgphQQ7WfXIGbRbmm"
    "k6opMBh3roE42KcotLFtqp0RRwLtcBRNtCdsrVsjiI1Lqz/lH+T61sGjSjQ3CHMuZYSQJZo/"
    "KrvzgQXpkaCTdbObxHqb6/+i1qaVOfEsvjoiyzTxJADvSytVtcTjijhPEV6XskJVHE1Zgl+7"
    "rATr/pDQkw6DPCNBS1+Y6fy7GstZALQXwEDN/qhQI9kWkHijT8ns+i1vGg00Mk/6J75arLhqc"
    "odWsdeG/M/moWgqQAnlZAGVtJI1OgeF5fsPpXu4kctOfuZlGjVZXQNW34aOzm8r8S0eVZitPl"
    "bhcPiR4gT/aSMz/wd8lZlzZYsje/Jr8u/YtlwjjreZrGRmG8KMOzukV3lLmMppXFMvl4bxv6Y"
    "FEmIuTsOhbLTwFgh7KYNjodLj/LsqRVfwz31PgWQFTEPICV7GCvgVlPRxnofqKSjgTWI4mxDh"
    "BpVcATvaoBl1L/6WLbFvBsoAUBItWwctO2xalKxF5szhGm8lccoc5MZr8kfE0uxMgsxz4er68"
    "iCID+rsCAQM="
)

CSRF_TOKEN = secrets.token_hex(24)
OP_LOCK = threading.Lock()
IP_CACHE_LOCK = threading.Lock()
IP_CACHE = {}
GEO_CACHE = {}
PROBE_STORE = {}

IP_RE = re.compile(r"^(?:(?:\d{1,3}\.){3}\d{1,3}|[0-9a-fA-F:]+)$")


def read_version():
    common_sh = PSIROUTE_DIR / "core" / "common.sh"
    try:
        text = common_sh.read_text(encoding="utf-8", errors="ignore")
        m = re.search(r'PSIROUTE_VERSION="([^"]+)"', text)
        if m:
            return m.group(1)
    except Exception:
        pass
    return "2.2.3"


def load_web_conf():
    cfg = {
        "WEB_PORT": "28419",
        "WEB_PATH": "pr-default",
        "WEB_HOST_IP": "127.0.0.1",
        "WEB_ENABLED": "1",
    }
    if WEB_CONF.exists():
        for line in WEB_CONF.read_text(encoding="utf-8", errors="ignore").splitlines():
            line = line.strip()
            if "=" in line and not line.startswith("#"):
                k, v = line.split("=", 1)
                cfg[k.strip()] = v.strip().strip('"').strip("'")
    return cfg


def save_web_conf(cfg):
    CONF_DIR.mkdir(parents=True, exist_ok=True)
    content = (
        f'WEB_PORT="{cfg["WEB_PORT"]}"\n'
        f'WEB_PATH="{cfg["WEB_PATH"]}"\n'
        f'WEB_HOST_IP="{cfg["WEB_HOST_IP"]}"\n'
        f'WEB_ENABLED="{cfg.get("WEB_ENABLED", "1")}"\n'
    )
    WEB_CONF.write_text(content, encoding="utf-8")
    os.chmod(WEB_CONF, 0o600)


def run_cmd(args, timeout=20):
    try:
        res = subprocess.run(
            args,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            stdin=subprocess.DEVNULL,
            text=True,
            timeout=timeout,
            env={**os.environ, "LC_ALL": "C"},
        )
        return res.returncode, res.stdout.strip(), res.stderr.strip()
    except Exception as exc:
        return 1, "", str(exc)


def read_locations():
    locs = []
    if not LOCATIONS_DB.exists():
        return locs
    for line in LOCATIONS_DB.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = line.strip()
        if not line:
            continue
        parts = line.split("|")
        if len(parts) >= 4 and parts[0].isdigit() and parts[3].isdigit():
            locs.append({
                "id": int(parts[0]),
                "code": parts[1],
                "name": parts[2],
                "port": int(parts[3]),
            })
    return locs


def get_location(loc_id):
    for loc in read_locations():
        if loc["id"] == loc_id:
            return loc
    return None


def get_running_ids():
    rc, out, _ = run_cmd([
        "systemctl", "list-units", "--type=service", "--state=running",
        "psiroute@*.service", "--no-legend",
    ], timeout=5)
    ids = set()
    if rc == 0 and out:
        for line in out.splitlines():
            m = re.search(r"@(\d+)\.service", line)
            if m:
                ids.add(int(m.group(1)))
    return ids


def is_watchdog_active():
    rc, _, _ = run_cmd(["systemctl", "is-active", "--quiet", "psiroute-watchdog.timer"], timeout=4)
    return rc == 0


def detect_panels():
    panels = []
    if Path("/etc/x-ui/x-ui.db").is_file():
        panels.append("3x-ui")
    if Path("/var/lib/marzban/xray_config.json").is_file():
        panels.append("Marzban")
    if Path("/var/lib/pasarguard/xray_config.json").is_file():
        panels.append("PasarGuard")
    if Path("/var/lib/marzneshin/xray_config.json").is_file():
        panels.append("Marzneshin")
    return panels


def get_node_metrics(loc_id):
    rc, out, _ = run_cmd([
        "systemctl", "show",
        "-p", "MainPID",
        "-p", "ActiveEnterTimestampMonotonic",
        f"psiroute@{loc_id}.service",
    ], timeout=4)
    pid = 0
    active_us = 0
    if rc == 0:
        for line in out.splitlines():
            if line.startswith("MainPID="):
                val = line.split("=", 1)[1].strip()
                if val.isdigit():
                    pid = int(val)
            elif line.startswith("ActiveEnterTimestampMonotonic="):
                val = line.split("=", 1)[1].strip()
                if val.isdigit():
                    active_us = int(val)
    if pid <= 0:
        pid_file = STATE_DIR / f"pid_{loc_id}.pid"
        if pid_file.is_file():
            txt = pid_file.read_text(encoding="utf-8", errors="ignore").strip()
            if txt.isdigit():
                pid = int(txt)

    cpu = 0.0
    ram_mb = 0.0
    if pid > 0:
        rc2, out2, _ = run_cmd(["ps", "-p", str(pid), "-o", "%cpu=,rss="], timeout=4)
        if rc2 == 0 and out2:
            parts = out2.split()
            if len(parts) >= 2:
                try:
                    cpu = round(float(parts[0]), 1)
                    ram_mb = round(float(parts[1]) / 1024.0, 1)
                except ValueError:
                    pass
        smaps = Path(f"/proc/{pid}/smaps_rollup")
        if smaps.is_file():
            try:
                vals = {}
                for line in smaps.read_text(encoding="utf-8", errors="ignore").splitlines():
                    for key in ("Pss_Anon:", "Private_Dirty:", "Pss:"):
                        if line.startswith(key):
                            vals[key] = int(line.split()[1])
                kb = vals.get("Pss_Anon:") or vals.get("Private_Dirty:") or vals.get("Pss:") or 0
                if kb > 0:
                    ram_mb = round(kb / 1024.0, 1)
            except Exception:
                pass

    uptime_str = "0s"
    if active_us > 0:
        try:
            boot_s = float(Path("/proc/uptime").read_text(encoding="utf-8").split()[0])
            diff_s = max(0, int((boot_s * 1_000_000 - active_us) // 1_000_000))
            if diff_s >= 3600:
                uptime_str = f"{diff_s // 3600}h{(diff_s % 3600) // 60}m"
            elif diff_s >= 60:
                uptime_str = f"{diff_s // 60}m{diff_s % 60}s"
            else:
                uptime_str = f"{diff_s}s"
        except Exception:
            pass

    return cpu, ram_mb, uptime_str


def fetch_exit_ip(port, timeout_s=3):
    for url in ("https://api.ipify.org", "https://icanhazip.com"):
        rc, out, _ = run_cmd([
            "curl", "-s", "--max-time", str(timeout_s),
            "--socks5-hostname", f"127.0.0.1:{port}", url,
        ], timeout=timeout_s + 2)
        val = out.strip()
        if rc == 0 and IP_RE.match(val):
            return val
    return ""


def fetch_geo_info(ip):
    if not ip or not IP_RE.match(ip):
        return "-"
    with IP_CACHE_LOCK:
        cached = GEO_CACHE.get(ip)
        if cached and time.time() - cached[1] < 3600:
            return cached[0]
    rc, out, _ = run_cmd([
        "curl", "-s", "--max-time", "3",
        f"http://ip-api.com/line/{ip}?fields=city,isp",
    ], timeout=5)
    geo = "-"
    if rc == 0 and out:
        lines = [l.strip() for l in out.splitlines() if l.strip()]
        if len(lines) >= 2:
            geo = f"{lines[0]} / {lines[1]}"[:34]
        elif len(lines) == 1:
            geo = lines[0][:34]
    with IP_CACHE_LOCK:
        GEO_CACHE[ip] = (geo, time.time())
    return geo


def measure_ping_ms(port):
    rc, out, _ = run_cmd([
        "curl", "-o", "/dev/null", "-s", "-w", "%{http_code} %{time_starttransfer}",
        "--max-time", "4", "--socks5-hostname", f"127.0.0.1:{port}",
        "https://cp.cloudflare.com/generate_204",
    ], timeout=6)
    if rc == 0 and out:
        parts = out.split()
        if len(parts) >= 2 and parts[0] == "204":
            try:
                ms = int(round(float(parts[1]) * 1000))
                if ms > 0:
                    return ms
            except ValueError:
                pass
    return None


def get_cached_ip_and_geo(loc_id, port, force_refresh=False):
    now = time.time()
    if not force_refresh:
        with IP_CACHE_LOCK:
            entry = IP_CACHE.get(loc_id)
            if entry and now - entry["ts"] < 20:
                return entry["ip"], entry["geo"]
    ip = fetch_exit_ip(port, timeout_s=3)
    geo = fetch_geo_info(ip) if ip else "-"
    with IP_CACHE_LOCK:
        IP_CACHE[loc_id] = {"ip": ip, "geo": geo, "ts": time.time()}
    return ip, geo


def invalidate_ip_cache(loc_id=None):
    with IP_CACHE_LOCK:
        if loc_id is None:
            IP_CACHE.clear()
        else:
            IP_CACHE.pop(loc_id, None)


def panel_sync_bash(action, code="", port=0, reload_flag="reload"):
    if code and not re.match(r"^[A-Z]{2,4}$", code):
        return
    if action == "upsert":
        cmd = (
            f'source "{PSIROUTE_DIR}/core/common.sh"; '
            f'source "{PSIROUTE_DIR}/modules/panel_sync.sh"; '
            f'panel_sync_upsert "{code}" "{int(port)}" "{reload_flag}" "quiet"'
        )
    elif action == "remove":
        cmd = (
            f'source "{PSIROUTE_DIR}/core/common.sh"; '
            f'source "{PSIROUTE_DIR}/modules/panel_sync.sh"; '
            f'panel_sync_remove "{code}" "{reload_flag}" "quiet"'
        )
    elif action == "remove_all":
        cmd = (
            f'source "{PSIROUTE_DIR}/core/common.sh"; '
            f'source "{PSIROUTE_DIR}/modules/panel_sync.sh"; '
            f'panel_sync_remove_all "quiet"'
        )
    elif action == "reload_all":
        cmd = (
            f'source "{PSIROUTE_DIR}/core/common.sh"; '
            f'source "{PSIROUTE_DIR}/modules/panel_sync.sh"; '
            f'for p in $(detect_installed_panels); do reload_panel_service "$p"; done'
        )
    else:
        return
    run_cmd(["bash", "-c", cmd], timeout=35)


def wait_for_node_ip(loc_id, port, max_wait=22):
    log_file = LOG_DIR / f"loc_{loc_id}.log"
    waited = 0
    while waited < max_wait:
        time.sleep(2)
        waited += 2
        rc, _, _ = run_cmd(["systemctl", "is-active", "--quiet", f"psiroute@{loc_id}.service"], timeout=4)
        if rc != 0:
            return False, ""
        tunnel_ready = False
        if log_file.is_file():
            try:
                txt = log_file.read_text(encoding="utf-8", errors="ignore")
                if '"count":1' in txt and '"noticeType":"Tunnels"' in txt:
                    tunnel_ready = True
            except Exception:
                pass
        if tunnel_ready or waited >= 10:
            ip = fetch_exit_ip(port, timeout_s=3)
            if ip:
                return True, ip
    return True, ""


def start_nodes(ids):
    results = []
    started_any = False
    for loc_id in ids:
        loc = get_location(loc_id)
        if not loc:
            results.append({"id": loc_id, "ok": False, "error": "Invalid location ID"})
            continue
        rc_act, _, _ = run_cmd(["systemctl", "is-active", "--quiet", f"psiroute@{loc_id}.service"], timeout=4)
        if rc_act == 0:
            ip, geo = get_cached_ip_and_geo(loc_id, loc["port"], force_refresh=True)
            panel_sync_bash("upsert", loc["code"], loc["port"], "no-reload")
            started_any = True
            results.append({"id": loc_id, "code": loc["code"], "ok": True, "already": True, "ip": ip, "geo": geo})
            continue
        run_cmd(["systemctl", "--no-ask-password", "enable", f"psiroute@{loc_id}.service"], timeout=10)
        run_cmd(["systemctl", "--no-ask-password", "start", f"psiroute@{loc_id}.service"], timeout=10)
        alive, ip = wait_for_node_ip(loc_id, loc["port"], max_wait=22)
        if not alive:
            results.append({"id": loc_id, "code": loc["code"], "ok": False, "error": "Service failed to start"})
            continue
        invalidate_ip_cache(loc_id)
        geo = fetch_geo_info(ip) if ip else "-"
        with IP_CACHE_LOCK:
            IP_CACHE[loc_id] = {"ip": ip, "geo": geo, "ts": time.time()}
        panel_sync_bash("upsert", loc["code"], loc["port"], "no-reload")
        started_any = True
        results.append({"id": loc_id, "code": loc["code"], "ok": True, "ip": ip, "geo": geo})
    if started_any:
        panel_sync_bash("reload_all")
    return results


def stop_nodes(ids=None, stop_all=False):
    if stop_all:
        running = sorted(get_running_ids())
        for loc_id in running:
            run_cmd(["systemctl", "--no-ask-password", "stop", f"psiroute@{loc_id}.service"], timeout=10)
            run_cmd(["systemctl", "--no-ask-password", "disable", f"psiroute@{loc_id}.service"], timeout=10)
            (STATE_DIR / f"pin_{loc_id}.entry").unlink(missing_ok=True)
            invalidate_ip_cache(loc_id)
        panel_sync_bash("remove_all")
        return {"stopped": running}

    stopped = []
    for loc_id in ids or []:
        loc = get_location(loc_id)
        if not loc:
            continue
        run_cmd(["systemctl", "--no-ask-password", "stop", f"psiroute@{loc_id}.service"], timeout=10)
        run_cmd(["systemctl", "--no-ask-password", "disable", f"psiroute@{loc_id}.service"], timeout=10)
        (STATE_DIR / f"pin_{loc_id}.entry").unlink(missing_ok=True)
        invalidate_ip_cache(loc_id)
        panel_sync_bash("remove", loc["code"], 0, "no-reload")
        stopped.append(loc_id)
    if stopped:
        panel_sync_bash("reload_all")
    return {"stopped": stopped}


def port_in_use(port):
    rc, out, _ = run_cmd(["ss", "-tuln"], timeout=4)
    if rc == 0:
        for line in out.splitlines():
            parts = line.split()
            if len(parts) >= 5 and parts[4].endswith(f":{port}"):
                return True
    return False


def change_node_port(loc_id, new_port):
    loc = get_location(loc_id)
    if not loc:
        return False, "Location not found."
    if new_port < PORT_MIN or new_port > PORT_MAX:
        return False, f"Port must be between {PORT_MIN} and {PORT_MAX}."
    http_port = new_port + HTTP_PORT_OFFSET
    if port_in_use(new_port) or port_in_use(http_port):
        return False, f"Port {new_port} (or paired {http_port}) is already in use."
    for other in read_locations():
        if other["id"] == loc_id:
            continue
        op = other["port"]
        if new_port in (op, op + HTTP_PORT_OFFSET) or http_port in (op, op + HTTP_PORT_OFFSET):
            return False, f"Port {new_port} conflicts with {other['code']} ({op})."
    hr_db = Path("/etc/hideroute/locations.db")
    if hr_db.is_file():
        for line in hr_db.read_text(encoding="utf-8", errors="ignore").splitlines():
            parts = line.split("|")
            if len(parts) >= 6 and parts[5].isdigit():
                hp = int(parts[5])
                if hp in (new_port, http_port):
                    return False, f"Port {new_port} conflicts with HideRoute ({hp})."

    new_lines = []
    for item in read_locations():
        p = new_port if item["id"] == loc_id else item["port"]
        new_lines.append(f'{item["id"]}|{item["code"]}|{item["name"]}|{p}')
    tmp_db = LOCATIONS_DB.with_suffix(".db.tmp")
    tmp_db.write_text("\n".join(new_lines) + "\n", encoding="utf-8")
    tmp_db.replace(LOCATIONS_DB)

    rc_act, _, _ = run_cmd(["systemctl", "is-active", "--quiet", f"psiroute@{loc_id}.service"], timeout=4)
    if rc_act == 0:
        run_cmd(["systemctl", "--no-ask-password", "restart", f"psiroute@{loc_id}.service"], timeout=12)
        invalidate_ip_cache(loc_id)
        panel_sync_bash("upsert", loc["code"], new_port, "reload")
    return True, f"Port updated to 127.0.0.1:{new_port}"


def find_free_probe_port():
    for p in range(59100, 59700):
        if not port_in_use(p) and not port_in_use(p + 200):
            return p
    return 59150


def cleanup_probe_entry(loc_id):
    entry = PROBE_STORE.pop(loc_id, None)
    if entry:
        shutil.rmtree(entry.get("dir", ""), ignore_errors=True)


def load_region_server_entries(code, exclude_ips, live_data):
    helper = PSIROUTE_DIR / "core" / "server_entries.py"
    if not helper.is_file():
        return []
    rc, out, _ = run_cmd([
        sys.executable, str(helper), "list", code,
        ",".join(sorted(exclude_ips)), str(live_data),
    ], timeout=18)
    entries = []
    if rc == 0 and out:
        for line in out.splitlines():
            if "|" in line:
                ip, hex_entry = line.split("|", 1)
                ip = ip.strip()
                hex_entry = hex_entry.strip()
                if ip and hex_entry:
                    entries.append((ip, hex_entry))
    return entries


def find_server_entry_for_probe(code, cand_ip, log_path, data_dir):
    helper = PSIROUTE_DIR / "core" / "server_entries.py"
    if not helper.is_file():
        return ""
    rc, out, _ = run_cmd([
        sys.executable, str(helper), "find", code, cand_ip, str(log_path), str(data_dir),
    ], timeout=12)
    return out.strip() if rc == 0 and out.strip() else ""


def run_single_probe(probe_dir, loc_code, s_port, h_port, target_entry="", cached_list=None, max_wait=16):
    data_dir = probe_dir / "data"
    if data_dir.exists():
        shutil.rmtree(data_dir, ignore_errors=True)
    data_dir.mkdir(parents=True, exist_ok=True)

    cfg_file = probe_dir / "config.json"
    if target_entry:
        cfg_obj = {
            "PropagationChannelId": "FFFFFFFFFFFFFFFF",
            "SponsorId": "FFFFFFFFFFFFFFFF",
            "TargetServerEntry": target_entry,
            "LocalSocksProxyPort": s_port,
            "LocalHttpProxyPort": h_port,
            "UseIndistinguishableTLS": True,
        }
    else:
        if cached_list and cached_list.is_file():
            shutil.copy2(cached_list, data_dir / "remote_server_list")
        cfg_obj = {
            "PropagationChannelId": "FFFFFFFFFFFFFFFF",
            "SponsorId": "FFFFFFFFFFFFFFFF",
            "RemoteServerListUrl": "https://s3.amazonaws.com//psiphon/web/mjr4-p23r-puwl/server_list_compressed",
            "RemoteServerListSignaturePublicKey": PSIPHON_PUBLIC_KEY,
            "RemoteServerListDownloadFilename": "remote_server_list",
            "EgressRegion": loc_code,
            "LocalSocksProxyPort": s_port,
            "LocalHttpProxyPort": h_port,
            "UseIndistinguishableTLS": True,
            "EmitDiagnosticNotices": True,
            "ConnectionWorkerPoolSize": 4,
            "ConnectionWorkerPoolMaxSize": 4,
        }

    cfg_file.write_text(json.dumps(cfg_obj, indent=2), encoding="utf-8")
    log_path = probe_dir / "probe.log"
    with log_path.open("w", encoding="utf-8") as lf:
        proc = subprocess.Popen(
            [str(PSIPHON_BIN), "-config", str(cfg_file), "-dataRootDirectory", str(data_dir)],
            stdout=lf,
            stderr=subprocess.STDOUT,
            stdin=subprocess.DEVNULL,
            env={**os.environ, "GOMAXPROCS": "1"},
        )
    cand_ip = ""
    cand_ping = None
    cand_geo = "-"
    try:
        waited = 0
        while waited < max_wait:
            time.sleep(2)
            waited += 2
            if proc.poll() is not None:
                break
            ready = False
            try:
                txt = log_path.read_text(encoding="utf-8", errors="ignore")
                if '"count":1' in txt and '"noticeType":"Tunnels"' in txt:
                    ready = True
            except Exception:
                pass
            if ready or waited >= (8 if target_entry else 10):
                cand_ip = fetch_exit_ip(s_port, timeout_s=3)
                if cand_ip:
                    break
        if cand_ip:
            cand_ping = measure_ping_ms(s_port)
            cand_geo = fetch_geo_info(cand_ip)
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=4)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=2)
    return cand_ip, cand_ping, cand_geo, log_path, data_dir


def probe_rotate_ip(loc_id, seen_list):
    loc = get_location(loc_id)
    if not loc:
        return None, "Location not found."
    rc_act, _, _ = run_cmd(["systemctl", "is-active", "--quiet", f"psiroute@{loc_id}.service"], timeout=4)
    if rc_act != 0:
        return None, "Location is not running."

    cur_ip = fetch_exit_ip(loc["port"], timeout_s=4)
    cur_ping = measure_ping_ms(loc["port"]) if cur_ip else None
    cur_geo = fetch_geo_info(cur_ip) if cur_ip else "-"

    seen = set(str(x) for x in (seen_list or []) if x)
    if cur_ip:
        seen.add(cur_ip)

    cleanup_probe_entry(loc_id)
    probe_dir = Path(tempfile.mkdtemp(prefix=f"web_probe_{loc_id}_", dir=str(STATE_DIR)))
    live_data = STATE_DIR / f"data_{loc_id}"
    cached_list = None
    if live_data.is_dir():
        for p in live_data.rglob("remote_server_list"):
            if p.is_file():
                cached_list = p
                break

    cand_ip = ""
    cand_ping = None
    cand_geo = "-"
    cand_entry = ""

    try:
        pool = load_region_server_entries(loc["code"], seen, live_data)
        for item_ip, item_hex in pool[:8]:
            s_port = find_free_probe_port()
            h_port = s_port + 200
            ip, ping, geo, _, _ = run_single_probe(
                probe_dir, loc["code"], s_port, h_port, target_entry=item_hex, max_wait=14,
            )
            if ip and ip not in seen:
                cand_ip, cand_ping, cand_geo, cand_entry = ip, ping, geo, item_hex
                break
    except Exception as exc:
        shutil.rmtree(probe_dir, ignore_errors=True)
        return None, str(exc)

    if not cand_ip or not cand_entry:
        shutil.rmtree(probe_dir, ignore_errors=True)
        return None, "No reachable pinnable server found in this batch. Click Next IP to try more servers."

    token = secrets.token_hex(12)
    PROBE_STORE[loc_id] = {
        "dir": str(probe_dir),
        "token": token,
        "entry": cand_entry,
        "expected_ip": cand_ip,
        "ts": time.time(),
    }
    return {
        "id": loc_id,
        "code": loc["code"],
        "name": loc["name"],
        "port": loc["port"],
        "current": {"ip": cur_ip or "connecting...", "ping_ms": cur_ping, "geo": cur_geo},
        "candidate": {"ip": cand_ip, "ping_ms": cand_ping, "geo": cand_geo, "token": token},
    }, None


def apply_rotate_ip(loc_id, token):
    loc = get_location(loc_id)
    entry = PROBE_STORE.get(loc_id)
    if not loc or not entry or not hmac.compare_digest(entry["token"], str(token)):
        return None, "No valid candidate probe found. Probe again."

    probe_dir = Path(entry["dir"])
    probe_data = probe_dir / "data"
    live_data = STATE_DIR / f"data_{loc_id}"
    pin_file = STATE_DIR / f"pin_{loc_id}.entry"
    cand_entry = str(entry.get("entry") or "").strip()

    if not probe_data.is_dir():
        cleanup_probe_entry(loc_id)
        return None, "Probe data expired. Probe again."

    prev_pin = pin_file.read_text(encoding="utf-8", errors="ignore").strip() if pin_file.is_file() else ""
    run_cmd(["systemctl", "--no-ask-password", "stop", f"psiroute@{loc_id}.service"], timeout=10)
    if cand_entry:
        pin_file.write_text(cand_entry + "\n", encoding="utf-8")
    else:
        pin_file.unlink(missing_ok=True)
    shutil.rmtree(live_data, ignore_errors=True)
    shutil.move(str(probe_data), str(live_data))
    cleanup_probe_entry(loc_id)
    run_cmd(["systemctl", "--no-ask-password", "start", f"psiroute@{loc_id}.service"], timeout=10)

    _, final_ip = wait_for_node_ip(loc_id, loc["port"], max_wait=24)
    if not final_ip:
        run_cmd(["systemctl", "--no-ask-password", "stop", f"psiroute@{loc_id}.service"], timeout=10)
        if prev_pin:
            pin_file.write_text(prev_pin + "\n", encoding="utf-8")
        else:
            pin_file.unlink(missing_ok=True)
        shutil.rmtree(live_data, ignore_errors=True)
        run_cmd(["systemctl", "--no-ask-password", "start", f"psiroute@{loc_id}.service"], timeout=10)
        invalidate_ip_cache(loc_id)
        return None, "Selected server did not reconnect after switch. Rolled back — click Next IP to pick another."

    final_ping = measure_ping_ms(loc["port"])
    final_geo = fetch_geo_info(final_ip)
    invalidate_ip_cache(loc_id)
    with IP_CACHE_LOCK:
        IP_CACHE[loc_id] = {"ip": final_ip, "geo": final_geo, "ts": time.time()}
    return {
        "id": loc_id,
        "code": loc["code"],
        "ip": final_ip,
        "ping_ms": final_ping,
        "geo": final_geo,
    }, None


def run_speedtest(target_id=None):
    running = get_running_ids()
    results = []
    for loc in read_locations():
        if loc["id"] not in running:
            continue
        if target_id is not None and loc["id"] != target_id:
            continue
        proxy = f'127.0.0.1:{loc["port"]}'
        ip = fetch_exit_ip(loc["port"], timeout_s=5)
        if not ip:
            results.append({
                "id": loc["id"],
                "code": loc["code"],
                "name": loc["name"],
                "port": loc["port"],
                "ip": "UNREACHABLE",
                "ping_ms": None,
                "loss_pct": 100,
                "dl_mbps": 0.0,
                "geo": "-",
            })
            continue

        ok_cnt = 0
        total_ms = 0
        for _ in range(5):
            ms = measure_ping_ms(loc["port"])
            if ms is not None:
                ok_cnt += 1
                total_ms += ms
        loss_pct = int(((5 - ok_cnt) * 100) / 5)
        avg_ms = int(round(total_ms / ok_cnt)) if ok_cnt > 0 else None

        _, dl_out, _ = run_cmd([
            "curl", "-o", "/dev/null", "-s",
            "-w", "%{size_download} %{time_total} %{time_starttransfer}",
            "--max-time", "10", "--socks5-hostname", proxy,
            "https://speed.cloudflare.com/__down?bytes=25000000",
        ], timeout=14)
        dl_mbps = 0.0
        parts = dl_out.split()
        if len(parts) >= 3:
            try:
                sz = float(parts[0])
                t_tot = float(parts[1])
                t_ttfb = float(parts[2])
                dt = t_tot - t_ttfb
                if sz > 0 and dt > 0.05:
                    dl_mbps = round((sz * 8.0) / (dt * 1_000_000.0), 1)
                elif sz > 0 and t_tot > 0:
                    dl_mbps = round((sz * 8.0) / (t_tot * 1_000_000.0), 1)
            except ValueError:
                pass

        geo = fetch_geo_info(ip)
        with IP_CACHE_LOCK:
            IP_CACHE[loc["id"]] = {"ip": ip, "geo": geo, "ts": time.time()}
        results.append({
            "id": loc["id"],
            "code": loc["code"],
            "name": loc["name"],
            "port": loc["port"],
            "ip": ip,
            "ping_ms": avg_ms,
            "loss_pct": loss_pct,
            "dl_mbps": dl_mbps,
            "geo": geo,
        })
    return results


def perform_self_update():
    tmp_dir = Path(tempfile.mkdtemp(prefix="pr_upd_"))
    try:
        tar_path = tmp_dir / "pr.tar.gz"
        rc, _, err = run_cmd([
            "curl", "-fsSL",
            "https://github.com/icubaby/PsiRoute/archive/refs/heads/main.tar.gz",
            "-o", str(tar_path),
        ], timeout=45)
        if rc != 0:
            return False, f"GitHub download failed: {err}"
        rc, _, err = run_cmd(["tar", "-xzf", str(tar_path), "-C", str(tmp_dir)], timeout=20)
        if rc != 0:
            return False, f"Extract failed: {err}"
        src_dir = tmp_dir / "PsiRoute-main"
        if not (src_dir / "bin" / "pr").is_file():
            return False, "Invalid update archive."

        for sub in ("bin", "core", "modules", "web"):
            (PSIROUTE_DIR / sub).mkdir(parents=True, exist_ok=True)
        shutil.copy2(src_dir / "bin" / "pr", PSIROUTE_DIR / "bin" / "pr")
        os.chmod(PSIROUTE_DIR / "bin" / "pr", 0o755)
        for sub in ("core", "modules"):
            for f in (src_dir / sub).iterdir():
                if f.is_file() and f.suffix in (".sh", ".py"):
                    dst = PSIROUTE_DIR / sub / f.name
                    shutil.copy2(f, dst)
                    os.chmod(dst, 0o755)
        if (src_dir / "web").is_dir():
            for f in (src_dir / "web").iterdir():
                if f.is_file():
                    dst = PSIROUTE_DIR / "web" / f.name
                    shutil.copy2(f, dst)
                    if f.suffix == ".py":
                        os.chmod(dst, 0o755)

        run_cmd(["ln", "-sf", str(PSIROUTE_DIR / "bin" / "pr"), "/usr/local/bin/pr"], timeout=5)
        run_cmd(["bash", "-c", (
            f'source "{PSIROUTE_DIR}/core/common.sh"; '
            f'source "{PSIROUTE_DIR}/modules/locations.sh"; '
            f'source "{PSIROUTE_DIR}/core/service.sh"; '
            f'source "{PSIROUTE_DIR}/modules/watchdog.sh"; '
            f'source "{PSIROUTE_DIR}/modules/web.sh"; '
            'sync_locations_db; install_systemd_template; ensure_watchdog_running; install_web_systemd_service; '
            'if grep -qa "UPX!" "${PSIROUTE_BIN}" 2>/dev/null; then '
            'rids=$(get_running_node_ids); '
            'for id in $rids; do systemctl --no-ask-password stop "psiroute@${id}.service" 2>/dev/null || true; done; '
            'unpack_psiphon_binary "${PSIROUTE_BIN}"; '
            'if ! grep -qa "UPX!" "${PSIROUTE_BIN}" 2>/dev/null; then '
            'echo "psiphon-tunnel-core-x86_64-unpacked" > "${PSIROUTE_DIR}/bin/.core_engine"; '
            'fi; '
            'for id in $rids; do systemctl --no-ask-password start "psiroute@${id}.service" 2>/dev/null || true; done; '
            'fi'
        )], timeout=45)

        def delayed_restart():
            time.sleep(1.5)
            run_cmd(["systemctl", "--no-ask-password", "restart", "psiroute-web.service"], timeout=10)

        threading.Thread(target=delayed_restart, daemon=True).start()
        return True, "Updated to latest version from GitHub. Reloading panel..."
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


def update_web_settings(action, custom_port=None):
    cfg = load_web_conf()
    old_port = int(cfg["WEB_PORT"])
    new_port = old_port
    new_path = cfg["WEB_PATH"]

    if action == "regenerate":
        alphabet = "abcdefghjkmnpqrstuvwxyz23456789"
        new_path = "pr-" + "".join(secrets.choice(alphabet) for _ in range(16))
    elif action == "port":
        if custom_port is None:
            for _ in range(50):
                cand = secrets.randbelow(20000) + 20000
                if not port_in_use(cand):
                    new_port = cand
                    break
        else:
            if not (1024 <= custom_port <= 65000):
                return False, "Port must be between 1024 and 65000.", ""
            if custom_port != old_port and port_in_use(custom_port):
                return False, f"Port {custom_port} is already in use.", ""
            for loc in read_locations():
                if custom_port in (loc["port"], loc["port"] + HTTP_PORT_OFFSET):
                    return False, f"Port {custom_port} conflicts with PsiRoute node.", ""
            new_port = custom_port
    else:
        return False, "Unknown setting action.", ""

    cfg["WEB_PORT"] = str(new_port)
    cfg["WEB_PATH"] = new_path
    save_web_conf(cfg)

    if new_port != old_port:
        run_cmd(["bash", "-c", (
            f'source "{PSIROUTE_DIR}/core/common.sh"; '
            f'source "{PSIROUTE_DIR}/modules/web.sh"; '
            f'ufw_delete_web_port "{old_port}"; ufw_allow_web_port "{new_port}"'
        )], timeout=10)

    new_url = f'http://{cfg["WEB_HOST_IP"]}:{new_port}/{new_path}/'

    def delayed_restart():
        time.sleep(1.2)
        run_cmd(["systemctl", "--no-ask-password", "restart", "psiroute-web.service"], timeout=10)

    threading.Thread(target=delayed_restart, daemon=True).start()
    return True, "Web Panel settings updated.", {"new_url": new_url, "new_port": new_port, "new_path": new_path}


def build_status_payload(force_refresh=False):
    cfg = load_web_conf()
    locs = read_locations()
    running = get_running_ids()
    total_cpu = 0.0
    total_ram = 0.0

    active_info = {}
    threads = []

    def worker(loc):
        cpu, ram_mb, uptime = get_node_metrics(loc["id"])
        ip, geo = get_cached_ip_and_geo(loc["id"], loc["port"], force_refresh=force_refresh)
        active_info[loc["id"]] = {
            "cpu": cpu,
            "ram_mb": ram_mb,
            "uptime": uptime,
            "ip": ip,
            "geo": geo,
        }

    for loc in locs:
        if loc["id"] in running:
            t = threading.Thread(target=worker, args=(loc,))
            t.start()
            threads.append(t)
    for t in threads:
        t.join(timeout=8)

    enriched = []
    for loc in locs:
        is_on = loc["id"] in running
        info = active_info.get(loc["id"], {})
        cpu = info.get("cpu", 0.0) if is_on else 0.0
        ram_mb = info.get("ram_mb", 0.0) if is_on else 0.0
        total_cpu += cpu
        total_ram += ram_mb
        enriched.append({
            "id": loc["id"],
            "code": loc["code"],
            "name": loc["name"],
            "port": loc["port"],
            "active": is_on,
            "cpu": cpu,
            "ram_mb": ram_mb,
            "uptime": info.get("uptime", "-") if is_on else "-",
            "exit_ip": info.get("ip", "") if is_on else "",
            "geo": info.get("geo", "-") if is_on else "-",
        })

    return {
        "version": read_version(),
        "github_url": GITHUB_URL,
        "telegram_url": TELEGRAM_URL,
        "watchdog_active": is_watchdog_active(),
        "panels": detect_panels(),
        "web_port": int(cfg["WEB_PORT"]),
        "web_path": cfg["WEB_PATH"],
        "web_url": f'http://{cfg["WEB_HOST_IP"]}:{cfg["WEB_PORT"]}/{cfg["WEB_PATH"]}/',
        "active_count": len(running),
        "total_count": len(locs),
        "total_cpu": round(total_cpu, 1),
        "total_ram_mb": round(total_ram, 1),
        "locations": enriched,
    }


def make_handler(secret_path):
    prefix = "/" + secret_path.strip("/")

    class PsiRouteHandler(BaseHTTPRequestHandler):
        server_version = ""
        sys_version = ""

        def log_message(self, format, *args):
            return

        def send_stealth_404(self):
            self.send_response(404)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", "9")
            self.end_headers()
            self.wfile.write(b"Not Found")

        def send_json(self, code, data):
            raw = json.dumps(data).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def read_json_body(self):
            length = int(self.headers.get("Content-Length", "0") or "0")
            if length <= 0 or length > 65536:
                return {}
            raw = self.rfile.read(length)
            try:
                return json.loads(raw.decode("utf-8"))
            except Exception:
                return {}

        def check_csrf(self):
            tok = self.headers.get("X-PsiRoute-Token", "")
            return bool(tok) and hmac.compare_digest(tok, CSRF_TOKEN)

        def do_GET(self):
            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path
            if path == prefix:
                self.send_response(302)
                self.send_header("Location", prefix + "/")
                self.end_headers()
                return
            if path == prefix + "/":
                if not INDEX_HTML.is_file():
                    self.send_stealth_404()
                    return
                html = INDEX_HTML.read_text(encoding="utf-8")
                inject = (
                    f'<script>window.__PSIROUTE_BASE__={json.dumps(prefix)};'
                    f'window.__PSIROUTE_TOKEN__={json.dumps(CSRF_TOKEN)};</script>'
                )
                html = html.replace("</head>", inject + "</head>", 1)
                raw = html.encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Cache-Control", "no-store")
                self.send_header("X-Frame-Options", "DENY")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)
                return

            if path == prefix + "/api/status":
                qs = urllib.parse.parse_qs(parsed.query)
                force = qs.get("refresh", ["0"])[0] == "1"
                self.send_json(200, build_status_payload(force_refresh=force))
                return

            self.send_stealth_404()

        def do_POST(self):
            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path
            if not path.startswith(prefix + "/api/"):
                self.send_stealth_404()
                return
            if not self.check_csrf():
                self.send_json(403, {"ok": False, "error": "Invalid session token. Reload page."})
                return

            endpoint = path[len(prefix + "/api/"):]
            body = self.read_json_body()

            if endpoint == "node/start":
                raw_ids = body.get("ids", [])
                ids = [int(x) for x in raw_ids if str(x).isdigit()]
                if not ids:
                    self.send_json(400, {"ok": False, "error": "No location IDs provided."})
                    return
                with OP_LOCK:
                    res = start_nodes(ids)
                self.send_json(200, {"ok": True, "results": res})
                return

            if endpoint == "node/stop":
                stop_all = bool(body.get("all", False))
                raw_ids = body.get("ids", [])
                ids = [int(x) for x in raw_ids if str(x).isdigit()]
                with OP_LOCK:
                    res = stop_nodes(ids=ids, stop_all=stop_all)
                self.send_json(200, {"ok": True, **res})
                return

            if endpoint == "autobest":
                try:
                    count = max(1, min(5, int(body.get("count", 2))))
                except ValueError:
                    count = 2
                with OP_LOCK:
                    running = get_running_ids()
                    to_start = [cid for cid in AUTO_BEST_CANDIDATES if cid not in running][:count]
                    res = start_nodes(to_start) if to_start else []
                self.send_json(200, {"ok": True, "results": res})
                return

            if endpoint == "node/port":
                try:
                    loc_id = int(body.get("id"))
                    new_port = int(body.get("port"))
                except (TypeError, ValueError):
                    self.send_json(400, {"ok": False, "error": "Invalid ID or port."})
                    return
                with OP_LOCK:
                    ok, msg = change_node_port(loc_id, new_port)
                self.send_json(200 if ok else 400, {"ok": ok, "message": msg})
                return

            if endpoint == "node/rotate/probe":
                try:
                    loc_id = int(body.get("id"))
                except (TypeError, ValueError):
                    self.send_json(400, {"ok": False, "error": "Invalid location ID."})
                    return
                seen = body.get("seen", [])
                with OP_LOCK:
                    data, err = probe_rotate_ip(loc_id, seen)
                if err:
                    self.send_json(400, {"ok": False, "error": err})
                else:
                    self.send_json(200, {"ok": True, "data": data})
                return

            if endpoint == "node/rotate/apply":
                try:
                    loc_id = int(body.get("id"))
                except (TypeError, ValueError):
                    self.send_json(400, {"ok": False, "error": "Invalid location ID."})
                    return
                tok = body.get("token", "")
                with OP_LOCK:
                    data, err = apply_rotate_ip(loc_id, tok)
                if err:
                    self.send_json(400, {"ok": False, "error": err})
                else:
                    self.send_json(200, {"ok": True, "data": data})
                return

            if endpoint == "node/rotate/cancel":
                try:
                    loc_id = int(body.get("id"))
                except (TypeError, ValueError):
                    self.send_json(400, {"ok": False, "error": "Invalid location ID."})
                    return
                with OP_LOCK:
                    cleanup_probe_entry(loc_id)
                self.send_json(200, {"ok": True})
                return

            if endpoint == "speedtest":
                raw_id = body.get("id")
                target_id = int(raw_id) if raw_id is not None and str(raw_id).isdigit() else None
                res = run_speedtest(target_id=target_id)
                self.send_json(200, {"ok": True, "results": res})
                return

            if endpoint == "update":
                with OP_LOCK:
                    ok, msg = perform_self_update()
                self.send_json(200 if ok else 500, {"ok": ok, "message": msg})
                return

            if endpoint == "web/settings":
                action = str(body.get("action", ""))
                raw_p = body.get("port")
                custom_port = int(raw_p) if raw_p is not None and str(raw_p).isdigit() else None
                with OP_LOCK:
                    ok, msg, extra = update_web_settings(action, custom_port=custom_port)
                payload = {"ok": ok, "message": msg}
                if isinstance(extra, dict):
                    payload.update(extra)
                self.send_json(200 if ok else 400, payload)
                return

            self.send_stealth_404()

    return PsiRouteHandler


class ReusableThreadingHTTPServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True


def main():
    cfg = load_web_conf()
    port = int(cfg["WEB_PORT"])
    secret_path = cfg["WEB_PATH"]
    handler = make_handler(secret_path)
    server = ReusableThreadingHTTPServer(("0.0.0.0", port), handler)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        for loc_id in list(PROBE_STORE.keys()):
            cleanup_probe_entry(loc_id)
        server.server_close()


if __name__ == "__main__":
    main()
