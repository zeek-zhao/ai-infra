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
# homepage 卡片（动态发现呈现最大化）：homepage 仅读取固定文件名（源码实证：
# settings/services/widgets/bookmarks/docker/kubernetes——custom-services 等不合并），
# 故写 services.yaml（部署侧 rw 挂载）；内容变化 → 重启 next-server
# （supervisor autorestart / 入口看护循环自动拉起——无热重载实证）
HP_CFG = os.environ.get("HOMEPAGE_SERVICES_YAML", "/opt/homepage/config/services.yaml")
HP_SITE = os.environ.get("SITE_DOMAIN", "gateway.lan")
HP_PORT = os.environ.get("GW_HTTPS_PORT", "443")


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


def render_homepage(services):
    """homepage 卡片合成：gateway 自身服务卡（统一质检/Homepage）+ 动态发现容器卡。

    v3-C 动态呈现：devbox 三卡（Web 终端/文件浏览/文件系统）静态卡移除——devbox
    容器带 ai-infra.service.* 标签在场时经动态组自动出卡（服务存在才呈现；
    缺席=零呈现，无 502 死卡）。href 一律走 gateway 反代路径，不新增直连暴露。
    VPN 管理卡：vpn 组件启用（GATEWAY_VPN!=none）才呈现（/vpn/ 管理页，
    vpn-reporter 生成；关闭=零呈现）。
    """
    lines = [
        "- Gateway:",
        "    - Homepage:",
        "        icon: homepage.png",
        f"        href: https://home.{HP_SITE}:{HP_PORT}",
        "        description: gateway 导航首页（服务门户）",
        "    - 统一质检:",
        "        icon: mdi-check-decagram",
        "        href: /selfcheck/",
        "        description: 统一质检中心（周期质检报告直出）",
    ]
    # v4.1：VPN 管理卡恒呈现（需求方拍板——VPN 入口默认可见；组件状态如实
    # 展示，二维码按启用态生成——门控只管 QR 生成不管入口呈现）
    vpn_mode = os.environ.get("GATEWAY_VPN", "none").strip()
    comps_on = [k for k in ("GATEWAY_TAILSCALE", "GATEWAY_EASYTIER", "GATEWAY_CLOUDFLARED")
                if os.environ.get(k, "").strip().lower() == "true"]
    vpn_state = "未启用" if (vpn_mode in ("", "none") and not comps_on) else \
        " / ".join([c.replace("GATEWAY_", "") for c in comps_on] + ([f"vpn:{vpn_mode}"] if vpn_mode not in ("", "none") else []))
    lines += [
        "    - VPN 管理:",
        "        icon: mdi-shield-vpn",
        "        href: /vpn/",
        f"        description: VPN 状态/认证与连接二维码（{vpn_state or '未启用'}）",
    ]
    if services:
        lines.append("- 动态发现服务:")
        for svc in services:
            lines.append(f"    - {svc['name']}:")
            lines.append("        icon: mdi-server-network")
            lines.append(f"        href: {svc['path']}/")
            lines.append(f"        description: {svc['host']}:{svc['port']}（标签发现·经 gateway 反代）")
    return "\n".join(lines) + "\n"


def restart_homepage():
    """重启 next-server（homepage 进程名已改名——/proc 扫描定位）。"""
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            with open(f"/proc/{pid}/cmdline", "rb") as fh:
                cmd = fh.read().decode(errors="replace").replace("\x00", " ")
        except OSError:
            continue
        if "next-server" in cmd:
            try:
                os.kill(int(pid), 15)
            except OSError:
                pass


def sync_homepage(services):
    """发现变化时重写 homepage 卡片（仅 gateway 镜像语境；变化触发 next-server 重启）。"""
    if not os.path.isdir(os.path.dirname(HP_CFG)):
        return False  # 非 gateway 镜像语境（BDD devbox 容器等）——跳过
    body = render_homepage(services)
    if os.path.isfile(HP_CFG):
        with open(HP_CFG, encoding="utf-8") as fh:
            if fh.read() == body:
                return False
    # 原地写（bind-mount 单文件挂载不可 rename 覆盖——os.replace EBUSY 实证）
    with open(HP_CFG, "w", encoding="utf-8") as fh:
        fh.write(body)
    restart_homepage()
    print(f"route-sync: homepage 卡片已更新（{len(services)} 动态服务）→ next-server 重启", flush=True)
    return True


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
        try:
            sync_homepage(services)  # homepage 卡片跟随发现清单（含首次对齐）
        except Exception as exc:  # homepage 语境异常不阻断路由同步
            print(f"route-sync: homepage 卡片更新异常（降级）: {exc}", flush=True)
        return True, services
    try:
        sync_homepage(services)  # 首轮对齐（部署初值=静态卡，route-sync 补动态卡）
    except Exception as exc:
        print(f"route-sync: homepage 卡片更新异常（降级）: {exc}", flush=True)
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
