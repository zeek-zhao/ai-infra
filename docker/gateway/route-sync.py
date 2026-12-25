#!/usr/bin/env python3
"""route-sync.py —— 服务路由动态发现（收敛 v2 核心）

标签约定（在跑服务容器声明）：
  ai-infra.service.port=<容器端口>     必填
  ai-infra.service.path=<网关路径前缀> 必填（如 /mcp、/svc）
  ai-infra.service.name=<名>           可选（缺省=容器名）

机制：经 docker.sock（只读）周期巡检带标签容器 → 拼装反代路由段
（handle <path>/* { reverse_proxy <容器名>:<端口> }）→ 原子写入
/etc/caddy/dynamic/ai-infra-services.caddy → 变化时 caddy reload 热加载。
主 Caddyfile（部署侧渲染，只读挂载）内 `import /etc/caddy/dynamic/*.caddy`。

仅 python3 stdlib；doc: docker.sock 只读 API（无写操作）。
"""
import json
import os
import socket
import time

SOCK = "/var/run/docker.sock"
OUT_DIR = os.environ.get("ROUTE_OUT_DIR", "/etc/caddy/dynamic")
OUT = os.path.join(OUT_DIR, "ai-infra-services.caddy")
INTERVAL = int(os.environ.get("ROUTE_SYNC_INTERVAL", "60"))
LABEL_PREFIX = "ai-infra.service."


def _sock_request(method, path):
    """经 docker.sock 的最小 HTTP 客户端（stdlib socket；只读 API）。"""
    req = f"{method} {path} HTTP/1.1\r\nHost: docker\r\nConnection: close\r\n\r\n"
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(5)
    try:
        s.connect(SOCK)
        s.sendall(req.encode())  # req 已 str
        buf = b""
        while True:
            chunk = s.recv(65536)
            if not chunk:
                break
            buf += chunk
    finally:
        s.close()
    head, _, body = buf.partition(b"\r\n\r\n")
    head_s = head.decode(errors="replace")
    # chunked 解包（docker sock API 返回 chunked——实证 body 前缀残留致 json 失败）
    if "chunked" in head_s.lower():
        out = b""
        rest = body
        while True:
            line_end = rest.find(b"\r\n")
            if line_end < 0:
                break
            size = int(rest[:line_end].split(b";")[0], 16)
            rest = rest[line_end + 2:]
            if size == 0:
                break
            out += rest[:size]
            rest = rest[size + 2:]
        body = out
    return head.decode(errors="replace"), body


def discover_services():
    """发现带 ai-infra.service.* 标签的在跑容器 → 路由服务清单。"""
    _, body = _sock_request("GET", "/containers/json?limit=100")
    items = json.loads(body.decode(errors="replace"))
    out = []
    for c in items:
        if c.get("State") != "running":
            continue
        labels = c.get("Labels") or {}
        port = labels.get(LABEL_PREFIX + "port")
        path = labels.get(LABEL_PREFIX + "path")
        if not port or not path:
            continue
        disp = labels.get(LABEL_PREFIX + "name") or (c.get("Names") or ["?"])[0].lstrip("/")
        # 反代目标=容器真实名（Docker DNS 按容器名解析——标签 name 仅展示用，
        # 标签名≠容器名时 DNS lookup 失败 502 实证）
        host = (c.get("Names") or ["?"])[0].lstrip("/")
        out.append({"name": disp, "host": host, "port": port, "path": path.rstrip("/")})
    out.sort(key=lambda x: x["path"])
    return out


def render_snippet(services):
    lines = ["# BEGIN ai-infra services（动态发现——勿手编，route-sync 管理）"]
    for svc in services:
        lines.append(f"handle {svc['path']}/* {{")
        lines.append(f"\treverse_proxy {svc['host']}:{svc['port']}")
        lines.append("}")
    lines.append("# END ai-infra services")
    return "\n".join(lines) + "\n"


def sync_once():
    services = discover_services()
    snippet = render_snippet(services)
    os.makedirs(OUT_DIR, exist_ok=True)
    changed = True
    if os.path.isfile(OUT):
        with open(OUT, encoding="utf-8") as fh:
            changed = fh.read() != snippet
    if changed:
        tmp = OUT + ".tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            fh.write(snippet)
        os.replace(tmp, OUT)
        return True, services
    return False, services


def main():
    print(f"route-sync: start（interval={INTERVAL}s out={OUT}）", flush=True)
    while True:
        try:
            changed, services = sync_once()
            if changed:
                for svc in services:
                    print(f"route-sync: 服务 {svc['path']} → {svc['host']}:{svc['port']}（{svc['name']}）", flush=True)
                print(f"route-sync: 变更 → {len(services)} 服务重载", flush=True)
                rc = os.system(
                    "caddy reload --config ${CADDYFILE:-/etc/caddy/Caddyfile} "
                    "--adapter caddyfile >/dev/null 2>&1"
                )
                print(f"route-sync: caddy reload rc={rc}", flush=True)
            else:
                print(f"route-sync: 无变化（{len(services)} 服务）", flush=True)
        except Exception as exc:  # sock 缺失=降级轮询（gateway 单机仍 serving）
            import traceback
            print(f"route-sync: 巡检异常（降级）: {exc}", flush=True)
            traceback.print_exc()
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
