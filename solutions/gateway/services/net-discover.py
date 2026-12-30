#!/usr/bin/env python3
"""net-discover.py —— ai-infra-net 容器发现器（事件触发渲染+热生效；非轮询）。

docker events（只读 socket）监听容器启停 → name↔IP 名录（shared-conf json）
→ caddy 反代段渲染（容器名=路由标识/IP=上游）→ caddy admin API 热加载。
发现范围=ai-infra-net 网络容器（bridge IP——host 网络容器无独立 IP 不入名录）。
"""
import json
import os
import socket as _s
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


def chown_sweep():
    """root 服务产物权限 sweep：runtime 挂载点文件/目录 → HOST_UID:HOST_GID（普通用户一致）。"""
    uid = os.environ.get("HOST_UID", "")
    gid = os.environ.get("HOST_GID", "")
    if not uid or not gid:
        return
    targets = [SHARED_DIR, "/var/log/gw", "/etc/caddy"]
    for t in targets:
        if not os.path.isdir(t):
            continue
        r = subprocess.run(["chown", "-R", f"{uid}:{gid}", t], capture_output=True)
        if r.returncode != 0:
            log(f"chown sweep 失败 {t}: {(r.stderr or b'')[-60:]}")


def render():
    # Caddyfile 种子（gateway-app 挂载 shared-conf 整目录=caddy 配置源——单点生成零时序竞争）
    try:
        caddy_dir = os.path.join(SHARED_DIR, "caddy")
        os.makedirs(caddy_dir, exist_ok=True)
        if not os.path.isfile(os.path.join(caddy_dir, "Caddyfile")):
            with open(os.path.join(caddy_dir, "Caddyfile"), "w", encoding="utf-8") as fh:
                fh.write("""{
\tadmin localhost:2019
}
https://:443 {
\ttls /certs/gateway.crt /certs/gateway.key
\troot * /srv/homepage
\tfile_server
\timport /etc/caddy/discover.caddy
}
http://:8000 {
\troot * /srv/homepage
\tfile_server
}
""")
        if not os.path.isfile(os.path.join(caddy_dir, "discover.caddy")):
            with open(os.path.join(caddy_dir, "discover.caddy"), "w", encoding="utf-8") as fh:
                fh.write("# BEGIN ai-infra-discover（发现器渲染——勿手改）\n# END ai-infra-discover\n")
    except Exception as exc:
        log(f"Caddyfile 种子失败: {str(exc)[:80]}")
    # ET toml 中转（gateway.yaml config_file → shared-conf/easytier/config.toml——
    # compose 目录挂载形态下 mountpoint 不可预建——目录挂载+启动前 cp 的单点实现）
    try:
        cfg_path = os.environ.get("CONFIG_YAML", "")
        if cfg_path and os.path.isfile(cfg_path):
            import yaml as _yaml
            et_src = ((_yaml.safe_load(open(cfg_path, encoding="utf-8")).get("components") or {})
                      .get("easytier") or {}).get("config_file") or ""
            if et_src and os.path.isfile(et_src):
                import shutil
                os.makedirs(os.path.join(SHARED_DIR, "easytier"), exist_ok=True)
                shutil.copy(et_src, os.path.join(SHARED_DIR, "easytier", "config.toml"))
                log(f"ET toml 中转: {et_src} → shared-conf/easytier/config.toml")
    except Exception as exc:
        log(f"ET toml 中转失败: {str(exc)[:80]}")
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
        with open(os.path.join(SHARED_DIR, "caddy", "Caddyfile"), "rb") as fh:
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
    # supervisor 常驻语义（exit 0 快退=supervisord FATAL 实测修复——events 流阻塞驻留）
    import urllib.parse as _up
    _filters = _up.quote('{"network": ["ai-infra-net"]}')
    try:
        _sck = _s.socket(_s.AF_UNIX, _s.SOCK_STREAM)
        _sck.settimeout(None)
        _sck.connect(SOCKET)
        _sck.sendall(f"GET /events?filters={_filters} HTTP/1.1\r\nHost: docker\r\n\r\n".encode())
        log("docker events 监听中（socket 流式——事件触发渲染+热加载）")
        _buf = b""
        while True:
            chunk = _sck.recv(65536)
            if not chunk:
                break
            _buf += chunk
            while b"\r\n" in _buf:
                line, _buf = _buf.split(b"\r\n", 1)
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
                    time.sleep(2)
                    render()
    except Exception as exc:
        log(f"events 流异常（30s 后重连）: {str(exc)[:80]}")
        time.sleep(30)
        main()

if __name__ == "__main__":
    main()
