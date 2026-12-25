#!/usr/bin/env python3
import json
import os
import re
import sys
import urllib.request
import zlib
from pathlib import Path

REMOTE_LIST_URL = "https://s3.amazonaws.com/psiphon/web/mjr4-p23r-puwl/server_list_compressed"
STATE_DIR = Path("/var/lib/psiroute")
SHARED_LIST = STATE_DIR / "remote_server_list"
IP_RE = re.compile(r"^(?:[0-9]{1,3}\.){3}[0-9]{1,3}$")


def ensure_remote_list(extra_dirs=None):
    candidates = []
    for d in (extra_dirs or []):
        if not d:
            continue
        p = Path(d)
        if p.is_file():
            candidates.append(p)
        elif p.is_dir():
            for name in ("remote_server_list",):
                f = p / name
                if f.is_file():
                    candidates.append(f)
            for f in p.rglob("remote_server_list"):
                if f.is_file():
                    candidates.append(f)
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
        req = urllib.request.Request(REMOTE_LIST_URL, headers={"User-Agent": "PsiRoute/2.0"})
        with urllib.request.urlopen(req, timeout=15) as r:
            raw = r.read()
        if len(raw) > 1000:
            STATE_DIR.mkdir(parents=True, exist_ok=True)
            SHARED_LIST.write_bytes(raw)
            return SHARED_LIST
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
        data_str = pkg.get("data", "")
        for line in data_str.splitlines():
            line = line.strip()
            if not line:
                continue
            try:
                decoded = bytes.fromhex(line)
                parts = decoded.split(b" ", 4)
                if len(parts) != 5:
                    continue
                obj = json.loads(parts[4].decode("utf-8"))
                entries.append((obj, line))
            except Exception:
                continue
    except Exception:
        pass
    return entries


def extract_entries_from_boltdb(bolt_path):
    entries = []
    try:
        raw = Path(bolt_path).read_bytes()
    except Exception:
        return entries

    seen_ips = set()
    anchor = b'"ipAddress":"'
    start = 0
    while True:
        idx = raw.find(anchor, start)
        if idx < 0:
            break
        start = idx + len(anchor)
        open_idx = raw.rfind(b"{", max(0, idx - 512), idx)
        if open_idx < 0:
            continue
        depth = 0
        in_str = False
        esc = False
        end_idx = -1
        limit = min(len(raw), open_idx + 12000)
        for j in range(open_idx, limit):
            b = raw[j]
            if in_str:
                if esc:
                    esc = False
                elif b == 92:
                    esc = True
                elif b == 34:
                    in_str = False
            else:
                if b == 34:
                    in_str = True
                elif b == 123:
                    depth += 1
                elif b == 125:
                    depth -= 1
                    if depth == 0:
                        end_idx = j + 1
                        break
        if end_idx < 0:
            continue
        blob = raw[open_idx:end_idx]
        try:
            obj = json.loads(blob.decode("utf-8"))
            ip = obj.get("ipAddress", "")
            if ip and IP_RE.match(ip) and obj.get("sshHostKey") and ip not in seen_ips:
                seen_ips.add(ip)
                compact = json.dumps(obj, separators=(",", ":")).encode("utf-8")
                hex_entry = (b"0 0 0 0 " + compact).hex()
                entries.append((obj, hex_entry))
        except Exception:
            continue
    return entries


def load_region_entries(region, extra_dirs=None):
    rsl = ensure_remote_list(extra_dirs=extra_dirs)
    all_entries = decode_entries_from_rsl(rsl) if rsl else []
    by_ip = {}
    for obj, hex_line in all_entries:
        if region and obj.get("region") != region:
            continue
        ip = obj.get("ipAddress", "")
        if ip and IP_RE.match(ip):
            by_ip[ip] = (obj, hex_line)

    for d in (extra_dirs or []):
        if not d:
            continue
        p = Path(d)
        if p.is_dir():
            for bf in p.rglob("psiphon.boltdb"):
                for obj, hex_line in extract_entries_from_boltdb(bf):
                    if region and obj.get("region") != region:
                        continue
                    ip = obj.get("ipAddress", "")
                    if ip and ip not in by_ip:
                        by_ip[ip] = (obj, hex_line)
    return list(by_ip.values())


def parse_active_diag_id(log_path):
    if not log_path or not Path(log_path).is_file():
        return ""
    diag = ""
    try:
        for line in Path(log_path).read_text(encoding="utf-8", errors="ignore").splitlines():
            if '"ActiveTunnel"' in line or '"ConnectedServer"' in line:
                try:
                    ev = json.loads(line)
                    d = ev.get("data", {})
                    if isinstance(d, dict) and d.get("diagnosticID"):
                        diag = str(d["diagnosticID"])
                except Exception:
                    pass
    except Exception:
        pass
    return diag


def cmd_list(region, exclude_csv, extra_dir):
    excluded = set(x.strip() for x in exclude_csv.split(",") if x.strip())
    entries = load_region_entries(region, extra_dirs=[extra_dir] if extra_dir else None)
    out = []
    for obj, hex_line in entries:
        ip = obj.get("ipAddress", "")
        if not ip or ip in excluded:
            continue
        out.append((ip, hex_line))
    out.sort(key=lambda x: x[0])
    for ip, hex_line in out:
        print(f"{ip}|{hex_line}")


def cmd_find(region, target_ip, log_path, extra_dir):
    entries = load_region_entries(region, extra_dirs=[extra_dir] if extra_dir else None)
    if target_ip:
        for obj, hex_line in entries:
            if obj.get("ipAddress") == target_ip:
                print(hex_line)
                return 0
    diag = parse_active_diag_id(log_path)
    if diag and len(diag) >= 8:
        for obj, hex_line in entries:
            tag = obj.get("tag") or ""
            if tag.startswith(diag):
                print(hex_line)
                return 0
    return 1


def main():
    if len(sys.argv) < 2:
        sys.exit(2)
    action = sys.argv[1]
    if action == "list":
        region = sys.argv[2] if len(sys.argv) > 2 else ""
        exclude = sys.argv[3] if len(sys.argv) > 3 else ""
        extra = sys.argv[4] if len(sys.argv) > 4 else ""
        cmd_list(region, exclude, extra)
    elif action == "find":
        region = sys.argv[2] if len(sys.argv) > 2 else ""
        ip = sys.argv[3] if len(sys.argv) > 3 else ""
        log_p = sys.argv[4] if len(sys.argv) > 4 else ""
        extra = sys.argv[5] if len(sys.argv) > 5 else ""
        sys.exit(cmd_find(region, ip, log_p, extra))
    else:
        sys.exit(2)


if __name__ == "__main__":
    main()
