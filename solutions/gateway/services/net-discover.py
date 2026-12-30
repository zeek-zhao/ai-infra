#!/usr/bin/env python3
"""net-discover.py —— ai-infra-net 容器发现器（事件触发渲染+热生效；非轮询）。

docker events（只读 socket）监听容器启停 → name↔IP 名录（shared-conf json）
→ caddy 反代段渲染（容器名=路由标识/IP=上游）→ caddy admin API 热加载。
发现范围=ai-infra-net 网络容器（bridge IP——host 网络容器无独立 IP 不入名录）。
"""
import json
import os
import re
import subprocess
import sys
import time

SHARED_DIR = os.environ.get("SHARED_CONF_DIR", "/opt/ai-infra/shared-conf")
CADDY_ADMIN = os.environ.get("CADDY_ADMIN", "localhost:2019")
NETWORK = os.environ.get("DISCOVER_NETWORK", "ai-infra-net")


def log(msg):
    print(f"net-discover: {msg}", flush=True)


import urllib.request
SOCKET = os.environ.get("DOCKER_SOCKET", "/var/run/docker.sock")


def _api(method, path, timeout=15):
    """docker socket HTTP API（只读形态——events/inspect/ps 全走 API 零 CLI 依赖）。"""
    import socket as _s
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
    """name↔IP 名录（docker API /containers/json——ai-infra-net 网络容器 bridge IP）。"""
    body = _api("GET", f"/containers/json?filters={{\"network\": [\"{NETWORK}\"]}}")
    rows = []
    for line in body.splitlines():
        try:
            c = json.loads(line)
        except Exception:
            continue
        name = (c.get("Names") or [""])[0].lstrip("/")
        nets = (c.get("NetworkSettings", {}) or {}).get("Networks", {}) or {}
        ip = ""
        for netinfo in nets.values():
            ip = netinfo.get("IPAddress") or ""
            if ip:
                break
        if name and ip:
            rows.append({"name": name, "ip": ip, "role": ""})
    return rows


def render():
    rows = build_registry()
    os.makedirs(SHARED_DIR, exist_ok=True)
    with open(os.path.join(SHARED_DIR, "registry.json"), "w", encoding="utf-8") as fh:
        json.dump({"ts": time.strftime("%Y-%m-%d %H:%M:%S %z"), "network": NETWORK,
                   "containers": rows}, fh, ensure_ascii=False, indent=2)
    # caddy 反代段（按名语义路由：/devbox/ → devbox-dsh 等——路由名=容器名）
    seg = ["# BEGIN ai-infra-discover（发现器渲染——勿手改）"]
    for row in rows:
        seg.append(f"handle /{row['name']}/* {{")
        seg.append(f"\treverse_proxy {row['ip']}:{{{{upstream_port}}}}")
        seg.append("}")
    seg.append("# END ai-infra-discover")
    with open(os.path.join(SHARED_DIR, "discover.caddy"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(seg) + "\n")
    log(f"名录渲染: {len(rows)} 容器（{[r['name'] for r in rows]}）")
    reload_caddy()


def reload_caddy():
    """caddy admin API 热加载（localhost:2019——host 栈零 exec）。"""
    try:
        import urllib.request
        with open(os.path.join(SHARED_DIR, "..", "caddy", "Caddyfile"), "rb") as fh:
            cfg = fh.read()
        req = urllib.request.Request(f"http://{CADDY_ADMIN}/load", data=cfg, method="POST")
        req.add_header("Content-Type", "text/caddyfile")
        r = urllib.request.urlopen(req, timeout=10)
        log(f"caddy 热加载 rc={r.status}")
    except Exception as exc:
        log(f"caddy 热加载失败（配置目录挂载形态——容器日志为准）: {str(exc)[:80]}")


def main():
    render()  # 起始全量
    if "--once" in sys.argv:
        return
    # docker events 事件触发（容器启停——network 过滤）
    body = _api("GET", f"/events?filters={{\"network\": [\"{NETWORK}\"]}}&filters={{\"event\": [\"start\", \"stop\", \"die\"]}}", timeout=None)
    log("docker events 监听中（ai-infra-net 启停——事件触发渲染+热加载）")
    for raw in body.splitlines():
        if not raw.strip():
            continue
        try:
            ev = json.loads(raw)
        except Exception:
            continue
        name = ((ev.get("Actor") or {}).get("Attributes") or {}).get("name", "")
        action = ev.get("Action", "")
        if name:
            log(f"事件: {name} {action}")
        time.sleep(2)  # 事件抖动收敛
        render()


if __name__ == "__main__":
    main()
