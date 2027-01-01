#!/usr/bin/env python3
"""net-discover v2 —— 配置化网络列表发现器（事件触发+周期兜底；种子先行零报错）。

docker events（只读 socket）监听容器启停 + 周期兜底（NET_PAGE_REFRESH 缺省 60s）：
起始全量=名录（容器条目+宿主条目）→ caddy-render 种子链 → net-page 渲染 → admin API 热加载（仅反代段变化）。
发现范围=DISCOVER_NETWORKS 配置列表（零硬编码）；宿主条目=HOST_LAN_IPS 全集（含宿主出网 IP）。
职能边界：零 ET toml 中转（归 net 域 et-toml-derive 实态交付）；单发现器纪律（route-sync 职能并入）。
"""
import json
import os
import re
import socket
import socket as _s
import subprocess
import sys
import time
import urllib.parse

SOCKET = os.environ.get("DOCKER_SOCKET", "/var/run/docker.sock")
APP_DATA = os.environ.get("APP_DATA_DIR", "/mnt/app-data")
NETWORKS = [n for n in os.environ.get("DISCOVER_NETWORKS", "").split() if n]
HOST_IPS = [ip for ip in os.environ.get("HOST_LAN_IPS", "").split() if ip]
REFRESH = int(os.environ.get("NET_PAGE_REFRESH", "60") or 60)
SCRIPTS = "/opt/ai-infra/scripts"


def log(msg):
    print(f"net-discover: {msg}", flush=True)


def _api(method, path, timeout=15):
    """docker socket HTTP API（只读形态——events/inspect/ps 全走 API 零 CLI 依赖）。"""
    sck = _s.socket(_s.AF_UNIX, _s.SOCK_STREAM)
    sck.settimeout(timeout)
    sck.connect(SOCKET)
    req = f"{method} {path} HTTP/1.0\r\nHost: docker\r\n\r\n"
    sck.sendall(req.encode())
    buf = b""
    while True:
        chunk = sck.recv(65536)
        if not chunk:
            break
        buf += chunk
    sck.close()
    body = buf.split(b"\r\n\r\n", 1)[-1]
    return body.decode(errors="replace")


def build_registry():
    """name↔IP 名录（docker API /containers/json ∩ DISCOVER_NETWORKS）+宿主条目（HOST_LAN_IPS 全集）。"""
    body = _api("GET", "/containers/json")
    items = []
    try:
        data = json.loads(body)
        if isinstance(data, list):
            items = [c for c in data if isinstance(c, dict)]
    except Exception:
        for line in body.splitlines():
            try:
                c = json.loads(line)
                if isinstance(c, dict):
                    items.append(c)
            except Exception:
                continue
    by_name = {}
    for c in items:
        name = (c.get("Names") or [""])[0].lstrip("/")
        nets = (c.get("NetworkSettings", {}) or {}).get("Networks", {}) or {}
        ports = [p for p in (c.get("Ports") or []) if isinstance(p, dict)]
        for netname, netinfo in nets.items():
            ip = netinfo.get("IPAddress") or ""
            if name and ip and netname in NETWORKS:
                by_name.setdefault((name, netname), {"ip": ip, "ports": ports})
    rows = [{"name": n, "network": net, "ip": v["ip"], "ports": v["ports"]}
            for (n, net), v in sorted(by_name.items())]
    for ip in HOST_IPS:
        rows.append({"name": "host", "network": "host", "ip": ip, "ports": []})
    return rows


def atom_json(path, obj):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(obj, fh, ensure_ascii=False, indent=2)
    os.replace(tmp, path)


def cert_san_ips(path):
    """门证书 SAN IP 项（消费产物解析——EASYTIER_IP 双源之二；零 toml 解析）。"""
    try:
        out = subprocess.run(["openssl", "x509", "-in", path, "-noout", "-ext", "subjectAltName"],
                             capture_output=True, text=True).stdout
        return re.findall(r"IP Address:(\d+\.\d+\.\d+\.\d+)", out)
    except Exception:
        return []


def gate_sources(net_data, host_ips):
    """门地址源（皆卷内 net 产出）：TS=旁证 tailscale.json 优先+状态表成功 url 回退；
    ET=状态表成功 url+证书 SAN IP 项排除 LAN 首址推导（cert-gen SAN 同源规则）。"""
    status = None
    try:
        with open(f"{net_data}/reports/network-status.json", encoding="utf-8") as fh:
            status = json.load(fh)
    except Exception:
        status = []
    ts_row = next((r for r in status if r.get("gate") == "Tailscale"), {})
    et_row = next((r for r in status if r.get("gate") == "EasyTier"), {})
    ts_j = None
    try:
        with open(f"{net_data}/reports/tailscale.json", encoding="utf-8") as fh:
            ts_j = json.load(fh)
    except Exception:
        pass
    ts_host = ""
    if isinstance(ts_j, dict) and ts_j.get("ok") and ts_j.get("dns_name"):
        ts_host = str(ts_j["dns_name"]).strip()
    if not ts_host and ts_row.get("status") == "成功" and ts_row.get("url"):
        ts_host = str(ts_row["url"]).strip()
    et_ip = ""
    if et_row.get("status") == "成功" and et_row.get("url"):
        et_ip = str(et_row["url"]).strip()
    if not et_ip:
        et_j = None
        try:
            with open(f"{net_data}/reports/easytier.json", encoding="utf-8") as fh:
                et_j = json.load(fh)
        except Exception:
            pass
        if isinstance(et_j, dict) and et_j.get("ok"):
            first_lan = host_ips[0] if host_ips else ""
            et_ip = next((ip for ip in cert_san_ips(f"{net_data}/certs/gateway-net.crt")
                          if ip != first_lan), "")
    return ts_host, et_ip


def _probe(host, ip, port, path="/healthz"):
    """SNI healthz 探针（app serving 视角）——HTTP 状态码或 0。"""
    try:
        import ssl
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        s = ctx.wrap_socket(socket.create_connection((ip, int(port)), timeout=6), server_hostname=host)
        s.sendall(f"GET {path} HTTP/1.0\r\nHost: {host}\r\n\r\n".encode())
        buf = s.recv(256).decode(errors="replace").splitlines()
        s.close()
        return int(buf[0].split()[1]) if buf else 0
    except Exception:
        return 0


def probe_gates(net_data, host_ips):
    """门实测态采集（app 探针视角——三门 healthz）→ gates-probe.json（页面实测列数据源）。"""
    ts_host, et_ip = gate_sources(net_data, host_ips)
    ts_ip = ""
    try:
        with open(f"{net_data}/reports/tailscale.json", encoding="utf-8") as fh:
            ts_ip = str(json.load(fh).get("ip4", "") or "").split("/")[0]
    except Exception:
        pass
    port_lan = os.environ.get("LAN_PORT", "8000")
    gates = {
        "lan": {"ok": _probe("localhost", "127.0.0.1", "443") == 200, "addr": "127.0.0.1:443/healthz"},
        "lan_port": {"ok": _probe("localhost", "127.0.0.1", port_lan) == 200,
                     "addr": f"127.0.0.1:{port_lan}/healthz"},
        "ts": {"ok": bool(ts_host) and _probe(ts_host, ts_ip or "127.0.0.1", "443") == 200,
               "addr": f"{ts_host}@{ts_ip or '?'}"},
        "et": {"ok": bool(et_ip) and _probe(et_ip, et_ip, "443") == 200, "addr": f"{et_ip}/healthz"},
        "cf": {"ok": None, "addr": "(凭据未决——CF 门未启用)"},
    }
    atom_json(f"{APP_DATA}/discover/gates-probe.json",
              {"ts": time.strftime("%Y-%m-%d %H:%M:%S %z"), "gates": gates})
    return gates


def run_step(script, label):
    r = subprocess.run([sys.executable, f"{SCRIPTS}/render/{script}"], capture_output=True, text=True)
    tail = (r.stdout or r.stderr or "").strip().splitlines()
    log(f"{label}: rc={r.returncode}" + (f" | {tail[-1][:160]}" if tail else ""))
    return r.returncode == 0


def render_full():
    """起始全量/事件触发：名录→种子渲染链（caddy-render）→门实测探针→NET 页面→admin 热加载。"""
    os.makedirs(f"{APP_DATA}/discover", exist_ok=True)
    rows = build_registry()
    atom_json(f"{APP_DATA}/discover/registry.json",
              {"ts": time.strftime("%Y-%m-%d %H:%M:%S %z"), "networks": NETWORKS,
               "containers": rows})
    log(f"名录渲染: {len(rows)} 行（容器 {sum(1 for r in rows if r['name'] != 'host')}；宿主条目 {len(HOST_IPS)} IP；网络 {NETWORKS}）")
    ok1 = run_step("caddy-render.py", "种子渲染链")
    probe_gates(os.environ.get("NET_DATA_DIR", "/mnt/net-data"), HOST_IPS)
    ok2 = run_step("net-page-render.py", "NET 页面")
    reload_caddy()
    return ok1 and ok2


def render_page():
    """周期兜底轻量路径：名录+门实测探针+页面刷新（状态表/证书由消费卷刷新传导）。"""
    rows = build_registry()
    atom_json(f"{APP_DATA}/discover/registry.json",
              {"ts": time.strftime("%Y-%m-%d %H:%M:%S %z"), "networks": NETWORKS,
               "containers": rows})
    probe_gates(os.environ.get("NET_DATA_DIR", "/mnt/net-data"), HOST_IPS)
    return run_step("net-page-render.py", "NET 页面兜底")


def reload_caddy():
    """caddy admin API 热加载（localhost:2019；caddy 未起/渲染失败=容忍跳过——启动期常态）。"""
    try:
        import urllib.request
        with open(f"{APP_DATA}/caddy/Caddyfile", "rb") as fh:
            cfg = fh.read()
        req = urllib.request.Request(f"http://{os.environ.get('CADDY_ADMIN', 'localhost:2019')}/load",
                                     data=cfg, method="POST")
        req.add_header("Content-Type", "text/caddyfile")
        r = urllib.request.urlopen(req, timeout=10)
        log(f"caddy 热加载 rc={r.status}")
    except Exception as exc:
        log(f"caddy 热加载跳过（未运行或失败——启动期常态）: {str(exc)[:80]}")


def main():
    if not NETWORKS:
        log("DISCOVER_NETWORKS 为空——配置化网络列表缺失（up 前置校验应拦截）；按空名录续跑")
    render_full()
    if "--once" in sys.argv:
        return
    log(f"docker events 监听中（socket 流式——事件触发全量渲染；{REFRESH}s 周期兜底页面）")
    filters = urllib.parse.quote(json.dumps({"type": ["container"]}))
    buf = b""
    last_full = time.time()
    while True:
        try:
            sck = _s.socket(_s.AF_UNIX, _s.SOCK_STREAM)
            sck.settimeout(REFRESH)
            sck.connect(SOCKET)
            sck.sendall(f"GET /events?filters={filters} HTTP/1.1\r\nHost: docker\r\n\r\n".encode())
            buf = b""
            while True:
                chunk = sck.recv(65536)
                if not chunk:
                    break
                buf += chunk
                while b"\r\n" in buf:
                    line, buf = buf.split(b"\r\n", 1)
                    text = line.decode(errors="replace")
                    if not text.startswith("{"):
                        continue
                    try:
                        ev = json.loads(text)
                    except Exception:
                        continue
                    name = ((ev.get("Actor") or {}).get("Attributes") or {}).get("name", "")
                    action = ev.get("Action", "")
                    if name:
                        log(f"事件: {name} {action}")
                        time.sleep(2)  # 防抖——容器启停连发归并
                        render_full()
                        last_full = time.time()
            sck.close()
        except _s.timeout:
            sck.close()
        except Exception as exc:
            log(f"events 流异常（重连）: {str(exc)[:80]}")
            time.sleep(5)
            continue
        # 周期兜底：REFRESH 到期无事件——轻量刷新名录+页面（状态表/证书刷新传导）
        if time.time() - last_full >= REFRESH:
            render_page()
            last_full = time.time()


if __name__ == "__main__":
    main()
