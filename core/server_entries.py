#!/usr/bin/env python3
import json
import os
import socket
import sys
import urllib.request
import zlib
from pathlib import Path

REMOTE_LIST_URL = "https://s3.amazonaws.com/psiphon/web/mjr4-p23r-puwl/server_list_compressed"
STATE_DIR = Path("/var/lib/psiroute")
SHARED_LIST = STATE_DIR / "remote_server_list"


def ensure_remote_list(extra_dirs=None):
    candidates = []
    for d in (extra_dirs or []):
        if not d:
            continue
        p = Path(d)
        if p.is_file():
            candidates.append(p)
        elif p.is_dir():
            f = p / "remote_server_list"
            if f.is_file():
                candidates.append(f)
            for sub in p.rglob("remote_server_list"):
                if sub.is_file():
                    candidates.append(sub)
    if SHARED_LIST.is_file():
        candidates.append(SHARED_LIST)
    if STATE_DIR.is_dir():
        for f in STATE_DIR.glob("data_*/remote_server_list"):
            if f.is_file():
                candidates.append(f)

    for c in candidates:
        try:
            if c.stat().st_size > 1000:
                if c != SHARED_LIST:
                    try:
                        STATE_DIR.mkdir(parents=True, exist_ok=True)
                        SHARED_LIST.write_bytes(c.read_bytes())
                    except Exception:
                        pass
                return c
        except Exception:
            continue

    try:
        req = urllib.request.Request(REMOTE_LIST_URL, headers={"User-Agent": "PsiRoute/2.1"})
        with urllib.request.urlopen(req, timeout=15) as r:
            raw = r.read()
        if len(raw) > 1000:
            try:
                STATE_DIR.mkdir(parents=True, exist_ok=True)
                SHARED_LIST.write_bytes(raw)
                return SHARED_LIST
            except Exception:
                pass
    except Exception:
        pass
    return None


def decode_entries_from_rsl(rsl_path):
    entries = []
    try:
        raw = Path(rsl_path).read_bytes()
        try:
            dec = zlib.decompress(raw)
        except zlib.error:
            dec = zlib.decompress(raw, 16 + zlib.MAX_WBITS)
        pkg = json.loads(dec.decode("utf-8", errors="ignore"))
        for line in pkg.get("data", "").splitlines():
            line = line.strip()
            if not line:
                continue
            try:
                parts = bytes.fromhex(line).split(b" ", 4)
                if len(parts) != 5:
                    continue
                obj = json.loads(parts[4].decode("utf-8"))
                entries.append((obj, line))
            except Exception:
                continue
    except Exception:
        pass
    return entries


def check_tcp_reachable(ip, ports, timeout=1.0):
    for p in ports:
        if not p or int(p) <= 0:
            continue
        try:
            with socket.create_connection((ip, int(p)), timeout=timeout):
                return True
        except Exception:
            continue
    return False


def cmd_list(region, exclude_csv, extra_dir):
    excluded = set(x.strip() for x in exclude_csv.split(",") if x.strip())
    rsl = ensure_remote_list(extra_dirs=[extra_dir] if extra_dir else None)
    if not rsl:
        return
    entries = decode_entries_from_rsl(rsl)
    out = []
    for obj, hex_line in entries:
        if region and obj.get("region") != region:
            continue
        ip = obj.get("ipAddress", "")
        if not ip or ip in excluded:
            continue
        caps = set(obj.get("capabilities") or [])
        if "OSSH" not in caps and "SSH" not in caps and "TLS" not in caps:
            continue
        ports = []
        for k in ("sshObfuscatedPort", "sshPort", "meekServerPort"):
            v = obj.get(k)
            if isinstance(v, int) and v > 0:
                ports.append(v)
        out.append((ip, hex_line, ports))

    from concurrent.futures import ThreadPoolExecutor

    def probe_one(item):
        ip, hex_line, ports = item
        ok = check_tcp_reachable(ip, ports, timeout=1.2)
        return (ok, ip, hex_line)

    reachable = []
    fallback = []
    if out:
        with ThreadPoolExecutor(max_workers=min(16, len(out))) as ex:
            for ok, ip, hex_line in ex.map(probe_one, out):
                if ok:
                    reachable.append((ip, hex_line))
                else:
                    fallback.append((ip, hex_line))

    import random
    random.shuffle(reachable)
    random.shuffle(fallback)
    ordered = reachable + fallback
    for ip, hex_line in ordered:
        print(f"{ip}|{hex_line}")


def cmd_find(region, target_ip, log_path, extra_dir):
    rsl = ensure_remote_list(extra_dirs=[extra_dir] if extra_dir else None)
    if not rsl:
        return 1
    entries = decode_entries_from_rsl(rsl)
    if target_ip:
        for obj, hex_line in entries:
            if region and obj.get("region") != region:
                continue
            if obj.get("ipAddress") == target_ip:
                print(hex_line)
                return 0
    diag = ""
    if log_path and Path(log_path).is_file():
        try:
            for line in Path(log_path).read_text(encoding="utf-8", errors="ignore").splitlines():
                if '"ActiveTunnel"' in line or '"ConnectedServer"' in line:
                    ev = json.loads(line)
                    d = ev.get("data", {})
                    if isinstance(d, dict) and d.get("diagnosticID"):
                        diag = str(d["diagnosticID"])
        except Exception:
            pass
    if diag and len(diag) >= 8:
        for obj, hex_line in entries:
            if region and obj.get("region") != region:
                continue
            if (obj.get("tag") or "").startswith(diag):
                print(hex_line)
                return 0
    return 1


def main():
    if len(sys.argv) < 2:
        sys.exit(2)
    action = sys.argv[1]
    if action == "list":
        cmd_list(
            sys.argv[2] if len(sys.argv) > 2 else "",
            sys.argv[3] if len(sys.argv) > 3 else "",
            sys.argv[4] if len(sys.argv) > 4 else "",
        )
    elif action == "find":
        sys.exit(cmd_find(
            sys.argv[2] if len(sys.argv) > 2 else "",
            sys.argv[3] if len(sys.argv) > 3 else "",
            sys.argv[4] if len(sys.argv) > 4 else "",
            sys.argv[5] if len(sys.argv) > 5 else "",
        ))
    else:
        sys.exit(2)


if __name__ == "__main__":
    main()
