#!/usr/bin/env python3
"""health-probe —— host 模式健康探测循环（60s；逐容器逐服务矩阵——需求方确认实施版）。

执行者口径（拍板）：B 实例（host）=全矩阵（宿主栈 internal 直连+docker.sock top 只读 proc 形态）；
A 实例（shared）=app 容器自身（netns 隔离实锚下上游 http/tcp 不可达——proxy 行如实 excluded）。
探测范围（调整②口径）：net 双容器与 TS/ET 网络层=excluded（零触碰零探测；caddy serving 层 healthz/TLS 保留）。
三形态：tcp（端口探活）/http（状态码∈预期集——401=上游鉴权透传、405=GET 流端点形态、200=页面/流式均可达）/
proc（docker.sock /containers/{id}/top 只读+supervisord pid——1800x 回环绑定五实例专此形态）。
产出（原子替换）：discover/gates-probe.json（LAN 实测+TS/ET excluded——NET 页实测列）
+reports/gateway-app-<实例>-report.yaml（containers 四分组 24 行——schema 对齐需求方扩展）
+report/index.html（inline CSS per 容器分节+TS/ET 两列入口——形态对齐 net report-refresh）。
零凭据：healthz 无鉴权/静态页/状态码断言/CERT_NONE/-k 口径。
"""
import base64
import json
import os
import socket
import ssl
import sys
import time

sys_dir = os.path.dirname(os.path.abspath(__file__))
render_dir = os.path.abspath(os.path.join(sys_dir, "..", "render"))
if render_dir not in sys.path:
    sys.path.insert(0, render_dir)

import report_render as rr  # noqa: E402

APP_DATA = os.environ.get("APP_DATA_DIR", "/mnt/app-data")
NET_DATA = os.environ.get("NET_DATA_DIR", "/mnt/net-data")
DOCKER_SOCK = os.environ.get("DOCKER_SOCKET", "/var/run/docker.sock")
INTERVAL = int(os.environ.get("HEALTH_INTERVAL", "60") or 60)
INSTANCE = os.environ.get("NET_MODE", "shared")
INSTANCE_LABEL = {"host": "gateway-app-host（B 实例）", "shared": "gateway-app（A 实例）"}.get(INSTANCE, INSTANCE)
APP_CONTAINER = "gateway-app-host" if INSTANCE == "host" else "gateway-app"
BIND_IF_TS = os.environ.get("BIND_IF_TS", "tailscale0")
BIND_IF_ET = os.environ.get("BIND_IF_ET", "easytier-host")
try:
    ACCESS_CFG = json.loads(os.environ.get("HEALTH_ACCESS", "{}") or "{}")
except Exception:
    ACCESS_CFG = {}
try:
    SITES_CFG = json.loads(os.environ.get("CADDY_SITES", "[]") or "[]")
except Exception:
    SITES_CFG = []
LAST_OK_PATH = os.path.join(APP_DATA, "discover", "health-last-ok.json")


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%S%z")


def access_var(key):
    """零硬编码 IP：access 值=配置值或变量键名占位（调整①口径）。"""
    v = ACCESS_CFG.get(key, "")
    return v if v else f"${{{key}}}"


def _tcp(ip, port):
    try:
        s = socket.create_connection((ip, int(port)), timeout=6)
        s.close()
        return True
    except Exception:
        return False


def _http_tls(host, ip, port, path="/healthz", method="GET", body=None, extra=None):
    try:
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        s = ctx.wrap_socket(socket.create_connection((ip, int(port)), timeout=6), server_hostname=host)
        head = f"{method} {path} HTTP/1.0\r\nHost: {host}\r\n"
        for k, v in (extra or {}).items():
            head += f"{k}: {v}\r\n"
        if body:
            head += f"Content-Length: {len(body)}\r\n"
        head += "\r\n"
        s.sendall(head.encode() + (body.encode() if body else b""))
        buf = s.recv(256).decode(errors="replace").splitlines()
        if not buf:
            buf = s.recv(256).decode(errors="replace").splitlines()
        s.close()
        return int(buf[0].split()[1]) if buf else 0
    except Exception:
        return 0


def _http_plain(ip, port, path="/"):
    try:
        s = socket.create_connection((ip, int(port)), timeout=6)
        s.sendall(f"{method_default(path)} {path} HTTP/1.0\r\nHost: {ip}\r\n\r\n".encode())
        buf = s.recv(256).decode(errors="replace").splitlines()
        s.close()
        return int(buf[0].split()[1]) if buf else 0
    except Exception:
        return 0


def method_default(path):
    return "GET"


def _ws_upgrade(ip="127.0.0.1", port=443, path="/dsh/ttyd/"):
    try:
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        s = ctx.wrap_socket(socket.create_connection((ip, int(port)), timeout=6), server_hostname="localhost")
        key_ws = base64.b64encode(b"gateway-app-health-probe").decode()
        s.sendall((f"GET {path} HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                   + "Sec-WebSocket-Key: " + key_ws + "\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
        buf = s.recv(256).decode(errors="replace").splitlines()
        if not buf:
            buf = s.recv(256).decode(errors="replace").splitlines()
        s.close()
        return int(buf[0].split()[1]) if buf else 0
    except Exception:
        return 0


def _tls_handshake(ip="127.0.0.1", port=443):
    try:
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        s = ctx.wrap_socket(socket.create_connection((ip, int(port)), timeout=6), server_hostname="localhost")
        s.close()
        return True
    except Exception:
        return False


def _supervisor_pid(conf, program):
    try:
        r = subprocess_run(["supervisorctl", "-c", conf, "pid", program])
        return int(r.strip()) if r.strip().isdigit() else 0
    except Exception:
        return 0


def subprocess_run(cmd):
    import subprocess
    r = subprocess.run(cmd, capture_output=True, text=True)
    return (r.stdout or "").strip()


def fresh(path, threshold=180):
    try:
        return (time.time() - os.path.getmtime(path)) <= threshold
    except Exception:
        return False


def docker_top(container):
    """docker API /containers/{id}/top?ps_args=aux（只读 proc 形态——零 docker CLI 零触碰）。"""
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(10)
        s.connect(DOCKER_SOCK)
        s.sendall(f"GET /containers/{container}/top?ps_args=aux HTTP/1.0\r\nHost: docker\r\n\r\n".encode())
        buf = b""
        while True:
            c = s.recv(65536)
            if not c:
                break
            buf += c
        s.close()
        body = json.loads(buf.split(b"\r\n\r\n", 1)[-1])
        return [" ".join(p) for p in body.get("Processes", [])]
    except Exception:
        return []


def proc_up(container, keyword):
    return any(keyword in l for l in docker_top(container))


def registry_ip(name):
    """上游 internal IP=discover registry 动态解析（零硬编码——重启换 IP 自适应）。"""
    try:
        with open(f"{APP_DATA}/discover/registry.json", encoding="utf-8") as fh:
            d = json.load(fh)
        for r in d.get("containers", []):
            if r.get("name") == name and r.get("ip"):
                return r["ip"]
    except Exception:
        pass
    return ""


def last_ok_mark(service, ok):
    try:
        data = json.load(open(LAST_OK_PATH, encoding="utf-8"))
    except Exception:
        data = {}
    ts = now()
    if ok:
        data[service] = ts
    else:
        data[service] = data.get(service, "")
    try:
        atomic(LAST_OK_PATH, json.dumps(data, ensure_ascii=False, indent=2))
    except Exception:
        pass
    return data[service]


def atomic(path, text):
    tmp = path + f".tmp.{os.getpid()}"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.replace(tmp, path)


def gate_urls(container_name, upstream_port):
    """栏②双形态（TS/ET——变量占位零硬编码；LAN 形态退役=⑥选型 a 保留键零渲染）。
    join：caddy_sites 条目 upstream host:port ↔ 行 container+端口（新增条目自动配套）。"""
    ts_url = et_url = "—"
    for s in SITES_CFG:
        up = str(s.get("upstream", ""))
        host, _, port = up.partition(":")
        if host == container_name and (not port or port == str(upstream_port)):
            path = str(s.get("path", "")).strip().rstrip("/")
            if path:
                ts_url = "${APP_TS_ENTRY}" + path + "/"
                et_url = "${APP_ET_ENTRY}" + path + "/"
            break
    return ts_url, et_url


def internal_for(container_name, port, form="host"):
    """栏①internal_url（registry 动态 IP+ports——零写死）。别名直用零冗余备注（形态语义=probe_form/列头）。"""
    ip = registry_ip(container_name)
    if form == "loopback":
        return f"127.0.0.1:{port}"
    if ip:
        return f"{ip}:{port}"
    return f"{container_name}:{port}"


def lan_for(container_name):
    """LAN 端口映射附加（Ports published 驱动——最多两个）。"""
    try:
        with open(f"{APP_DATA}/discover/registry.json", encoding="utf-8") as fh:
            d = json.load(fh)
        for r in d.get("containers", []):
            if r.get("name") == container_name:
                pubs = [f"{p.get('IP', '0.0.0.0')}:{p.get('PublicPort')}\u2192\u5bb9\u5668:{p.get('PrivatePort')}"
                        for p in (r.get("ports") or []) if p.get("PublicPort")]
                return " | ".join(pubs[:2]) if pubs else ""
    except Exception:
        pass
    return ""


def _row(container, service, port, probe_form, ok, url="", fail="", internal_url="", ts_url="—", et_url="—", lan_urls=""):
    return {"container": container, "service": service, "port": port, "probe_form": probe_form,
            "status": "ready" if ok else "down", "url": url, "probed_at": now(),
            "last_ok": last_ok_mark(f"{container}/{service}", ok), "fail_reason": "" if ok else fail,
            "access": {"internal_url": internal_url, "ts_url": ts_url, "et_url": et_url, "lan_urls": lan_urls}}


def _excluded_row(container, service, port, probe_form, reason):
    return {"container": container, "service": service, "port": port, "probe_form": probe_form,
            "status": "excluded", "url": "", "probed_at": now(), "last_ok": "", "fail_reason": reason,
            "access": {"internal_url": "excluded（net 域产物——零触碰零探测，调整②）",
                       "ts_url": "excluded（调整②）", "et_url": "excluded（调整②）"}}


def load_static_rows():
    """静态 overlay（report-static.yaml——需求方自改七字段：所属容器/服务/状态/端口/探测方式/内部网络/原因）。"""
    path = f"{APP_DATA}/report-static.yaml"
    if not os.path.isfile(path):
        return []
    import re
    rows, cur = [], None
    for line in open(path, encoding="utf-8"):
        line = line.rstrip()
        m = re.match(r"\s*-\s*container:\s*(\S+)", line)
        if m:
            cur = {"container": m.group(1)}
            rows.append(cur)
            continue
        if cur is None:
            continue
        for key in ("service", "status", "port", "probe", "net", "note"):
            m = re.match(rf"\s*{key}:\s*(.+)$", line)
            if m:
                cur[key] = m.group(1).strip().strip('"')
    return [r for r in rows if r.get("service")]


def build_containers(instance):
    """逐容器逐服务矩阵（行集按执行者口径差异化——状态如实）。"""
    groups = []
    app_name = APP_CONTAINER
    lan_port = os.environ.get("LAN_PORT", "8000")

    # ── app 容器组（双实例）──
    app_rows = []
    c_pid = _supervisor_pid("/opt/ai-infra/services/caddy/supervisord-caddy.conf", "caddy")
    h1 = _http_tls("localhost", "127.0.0.1", 443, "/healthz")
    h2 = _http_tls("localhost", "127.0.0.1", lan_port, "/healthz")
    tls = _tls_handshake()
    app_rows.append(_row(app_name, "caddy", "443/8000", "proc+http(200)x2+tls",
                         bool(c_pid) and h1 == 200 and h2 == 200 and tls,
                         "127.0.0.1:443（本机）+接口白名单（见 Caddyfile）",
                         fail=f"pid={bool(c_pid)} healthz443={h1} healthz{lan_port}={h2} tls={tls}",
                         internal_url="容器内 :443/:8000（宿主栈直绑——host 形态）", ts_url="—（本容器即网关入口）", et_url="—"))
    d_pid = _supervisor_pid("/opt/ai-infra/services/discover/supervisord-discover.conf", "net-discover")
    reg_ok = fresh(f"{APP_DATA}/discover/registry.json")
    page_ok = fresh(f"{APP_DATA}/net-page/index.html")
    app_rows.append(_row(app_name, "net-discover", "—", "proc+mtime",
                         bool(d_pid) and reg_ok and page_ok, "registry+page",
                         fail=f"pid={bool(d_pid)} registry_fresh={reg_ok} page_fresh={page_ok}",
                         internal_url="—（事件/周期无监听端口）", ts_url="—", et_url="—"))
    app_rows.append(_row(app_name, "health-probe", "—", "proc(self)", os.getpid() > 0, "self",
                         fail=f"pid={os.getpid()}", internal_url="—（60s 探测循环）", ts_url="—", et_url="—"))
    np_code = _http_tls("localhost", "127.0.0.1", 443, "/net/")
    np_body = False
    try:
        import urllib.request
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        b = urllib.request.urlopen("https://127.0.0.1:443/net/", timeout=6, context=ctx).read()
        np_body = "门状态".encode() in b
    except Exception:
        pass
    app_rows.append(_row(app_name, "net-page", "/net/", "http(200)+区块",
                         np_code == 200 and np_body, "/net/", fail=f"code={np_code} 区块={np_body}",
                         internal_url="caddy 同源 /net/", ts_url="/net/", et_url="/net/"))
    rp_code = _http_tls("localhost", "127.0.0.1", 443, "/report/")
    app_rows.append(_row(app_name, "report-page", "/report/", "http(200)",
                         rp_code == 200, "/report/", fail=f"code={rp_code}",
                         internal_url="caddy 同源 /report/", ts_url="/report/", et_url="/report/"))
    gl_ok = h1 == 200 and h2 == 200
    app_rows.append(_row(app_name, "gate-lan", "443/8000", "http(200)x2", gl_ok, "/healthz",
                         fail=f"443={h1} {lan_port}={h2}", internal_url="宿主栈 443/8000（host 形态）",
                         ts_url="/healthz（探针路径）", et_url="/healthz（探针路径）"))
    app_rows.append(_excluded_row(app_name, "gate-ts", "—", "excluded",
                                  "TS 网络层可达性=net 域产物（调整②）——caddy serving 层 healthz/TLS 保留"))
    app_rows.append(_excluded_row(app_name, "gate-et", "—", "excluded",
                                  "ET 网络层可达性=net 域产物（调整②）——caddy serving 层 healthz/TLS 保留"))
    px1 = _http_tls("localhost", "127.0.0.1", 443, "/dsh/")
    if instance == "host" or px1 == 200:
        app_rows.append(_row(app_name, "proxy-devbox", "/dsh/→8081", "http(200)",
                             px1 == 200, "/dsh/", fail=f"code={px1}",
                             internal_url=internal_for("devbox-dsh", 8081),
                             ts_url=gate_urls("devbox-dsh", 8081)[0], et_url=gate_urls("devbox-dsh", 8081)[1], lan_urls=lan_for("devbox-dsh")))
    else:
        app_rows.append(_excluded_row(app_name, "proxy-devbox", "/dsh/→8081", "http(200)",
                                      "A 实例 netns 上游不可达（隔离实锚）——B 门承载（拍板②）"))
    px2 = _http_tls("localhost", "127.0.0.1", 443, "/magpie/")
    if instance == "host" or px2 in (200, 401):
        app_rows.append(_row(app_name, "proxy-magpie", "/magpie/→3425", "http(200|401)",
                             px2 in (200, 401), "/magpie/", fail=f"code={px2}（预期集 200|401）",
                             internal_url=internal_for("magpie-gw", 3425),
                             ts_url=gate_urls("magpie-gw", 3425)[0], et_url=gate_urls("magpie-gw", 3425)[1]))
    else:
        app_rows.append(_excluded_row(app_name, "proxy-magpie", "/magpie/→3425", "http(200|401)",
                                      "A 实例 netns 上游不可达（隔离实锚）——B 门承载（拍板②）"))
    init = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"health-probe","version":"0.1"}}}'
    px3 = _http_tls("localhost", "127.0.0.1", 443, "/mcp/jenkins/zeek/mcp", method="POST", body=init,
                    extra={"Content-Type": "application/json", "Accept": "application/json, text/event-stream"})
    if instance == "host" or px3 in (200, 405):
        app_rows.append(_row(app_name, "proxy-mcp", "/mcp/→80", "http(200|405)",
                             px3 in (200, 405), "/mcp/jenkins/zeek/mcp", fail=f"code={px3}（预期集 200|405）",
                             internal_url=internal_for("mcp-gw", 80),
                             ts_url=gate_urls("mcp-gw", 80)[0], et_url=gate_urls("mcp-gw", 80)[1]))
    else:
        app_rows.append(_excluded_row(app_name, "proxy-mcp", "/mcp/→80", "http(200|405)",
                                      "A 实例 netns 上游不可达（隔离实锚）——B 门承载（拍板②）"))
    ws = _ws_upgrade()
    if instance == "host" or ws in (101, 200):
        app_rows.append(_row(app_name, "proxy-ttyd-ws", "/dsh/ttyd/→7681", "ws(101|200)",
                             ws in (101, 200), "/dsh/ttyd/",
                             fail=f"upgrade={ws}（预期 101=ws 升级；200=页面形态——协商竞态如实）",
                             internal_url=internal_for("devbox-dsh", 7681),
                             ts_url=gate_urls("devbox-dsh", 7681)[0], et_url=gate_urls("devbox-dsh", 7681)[1], lan_urls=lan_for("devbox-dsh")))
    else:
        app_rows.append(_excluded_row(app_name, "proxy-ttyd-ws", "/dsh/ttyd/→7681", "ws(101|200)",
                                      "A 实例 netns 上游不可达（隔离实锚）——B 门承载（拍板②）"))
    groups.append({"container": app_name, "services": app_rows})

    # ── 上游容器组（host 全矩阵——B 宿主栈 internal 直连实锚；shared 不进行集）──
    if instance == "host":
        dev_ip = registry_ip("devbox-dsh")
        dev_rows = []
        c = _http_plain(dev_ip, 8080, "/") if dev_ip else 0
        dev_rows.append(_row("devbox-dsh", "dsh-web", "8080", "http(200|401)",
                             c in (200, 401), f"/dsh/（上游 {dev_ip or 'registry 缺'}:8080）",
                             fail=f"code={c}（预期集 200|401——401=非信任 Host 鉴权）",
                             internal_url=internal_for("devbox-dsh", 8080),
                             ts_url=gate_urls("devbox-dsh", 8080)[0], et_url=gate_urls("devbox-dsh", 8080)[1], lan_urls=lan_for("devbox-dsh")))
        c = _http_plain(dev_ip, 8081, "/") if dev_ip else 0
        dev_rows.append(_row("devbox-dsh", "filebrowser", "8081", "http(200)",
                             c == 200, "/dsh/（上游 filebrowser --noauth）", fail=f"code={c}",
                             internal_url=internal_for("devbox-dsh", 8081),
                             ts_url=gate_urls("devbox-dsh", 8081)[0], et_url=gate_urls("devbox-dsh", 8081)[1]))
        c = _http_plain(dev_ip, 7681, "/") if dev_ip else 0
        dev_rows.append(_row("devbox-dsh", "ttyd", "7681", "http(200)",
                             c == 200, "/dsh/ttyd/（上游 ttyd）", fail=f"code={c}",
                             internal_url=internal_for("devbox-dsh", 7681),
                             ts_url=gate_urls("devbox-dsh", 7681)[0], et_url=gate_urls("devbox-dsh", 7681)[1]))
        t22 = _tcp(dev_ip, 22) if dev_ip else False
        dev_rows.append(_row("devbox-dsh", "sshd", "22", "tcp", t22, "tcp:22",
                             fail=f"tcp={'通' if t22 else '拒'}",
                             internal_url=internal_for("devbox-dsh", 22),
                             ts_url="—（非 http 协议）", et_url="—"))
        groups.append({"container": "devbox-dsh", "services": dev_rows})

        mag_ip = registry_ip("magpie-gw")
        mag_rows = []
        c = _http_plain(mag_ip, 3425, "/") if mag_ip else 0
        mag_rows.append(_row("magpie-gw", "magpie-api", "3425", "http(200|401)",
                             c in (200, 401), "/magpie/（上游 api）", fail=f"code={c}（预期集 200|401）",
                             internal_url=internal_for("magpie-gw", 3425),
                             ts_url=gate_urls("magpie-gw", 3425)[0], et_url=gate_urls("magpie-gw", 3425)[1]))
        c = _http_plain(mag_ip, 3430, "/") if mag_ip else 0
        mag_rows.append(_row("magpie-gw", "magpie-web", "3430", "http(200|401)",
                             c in (200, 401), "/magpie/（上游 web）", fail=f"code={c}（预期集 200|401）",
                             internal_url=internal_for("magpie-gw", 3430),
                             ts_url=gate_urls("magpie-gw", 3430)[0], et_url=gate_urls("magpie-gw", 3430)[1]))
        groups.append({"container": "magpie-gw", "services": mag_rows})

        mcp_ip = registry_ip("mcp-gw")
        mcp_rows = []
        c = _http_plain(mcp_ip, 80, "/") if mcp_ip else 0
        mcp_rows.append(_row("mcp-gw", "mcp-caddy", "80", "http(200)",
                             c == 200, "/mcp/（聚合入口）", fail=f"code={c}",
                             internal_url=internal_for("mcp-gw", 80),
                             ts_url=gate_urls("mcp-gw", 80)[0], et_url=gate_urls("mcp-gw", 80)[1]))
        for svc_name, port, kw in (("supergateway-github", "18001(loopback)", "--port 18001"),
                                   ("supergateway-jenkins-zeek", "18002(loopback)", "--port 18002"),
                                   ("supergateway-jenkins-legato", "18003(loopback)", "--port 18003"),
                                   ("supergateway-gerrit", "18004(loopback)", "--port 18004"),
                                   ("supergateway-atlassian", "18005(loopback)", "--port 18005")):
            up = proc_up("mcp-gw", kw)
            mcp_rows.append(_row("mcp-gw", svc_name, port, "proc(loopback——127.0.0.1 绑定外部不可直连)",
                                 up, f"proc:{kw}", fail=f"proc 在位={up}",
                                 internal_url=f"mcp-gw 内 127.0.0.1:{port}（仅容器内回环——经聚合面访问）",
                                 ts_url=f"/mcp/{svc_name.split(chr(45))[-1]}/mcp（经聚合面端点）",
                                 et_url=f"/mcp/{svc_name.split(chr(45))[-1]}/mcp（经聚合面端点）"))
        groups.append({"container": "mcp-gw", "services": mcp_rows})
        # 动态通用组（零改码语义）：caddy_sites 条目 upstream 容器不在已知组→http 探测行自动出现
        known = {g["container"] for g in groups}
        for s in SITES_CFG:
            up_host = str(s.get("upstream", "")).partition(":")[0]
            if not up_host or up_host in ("host",) or up_host in known:
                continue
            port_s = str(s.get("upstream", "")).partition(":")[2] or "80"
            ip = registry_ip(up_host)
            c = _http_plain(ip, port_s, "/") if ip else 0
            srow = _row(up_host, f"{s.get('name', '')}（动态通用组）", port_s, "http(200|401|405)",
                        c in (200, 401, 405), f"{access_var('APP_LAN_ENTRY')}{str(s.get('path', '')).rstrip('/')}/",
                        fail=f"code={c}", internal_url=internal_for(up_host, int(port_s) if port_s else 0),
                        ts_url=f"${{APP_TS_ENTRY}}{str(s.get('path', '')).rstrip('/')}/",
                        et_url=f"${{APP_ET_ENTRY}}{str(s.get('path', '')).rstrip('/')}/")
            groups.append({"container": up_host, "services": [srow]})
            known.add(up_host)
    return groups


EXCLUDED = [
    {"item": "gateway-net", "reason": "net 域容器——零触碰零探测（调整②）"},
    {"item": "gateway-net-host", "reason": "net 域容器——零触碰零探测（调整②）"},
    {"item": "gate-ts-network", "reason": "TS 网络层可达性=net 域产物——excluded（caddy serving 层 healthz/TLS 保留）"},
    {"item": "gate-et-network", "reason": "ET 网络层可达性=net 域产物——excluded（caddy serving 层 healthz/TLS 保留）"},
]


def probe_gates_lan_only():
    """门探针（调整②收窄）：LAN/入口端口实测保留；TS/ET=excluded（net 域产物——零探测）。"""
    port_lan = os.environ.get("LAN_PORT", "8000")
    return {
        "lan": {"ok": _http_tls("localhost", "127.0.0.1", "443", "/healthz") == 200, "addr": "127.0.0.1:443/healthz"},
        "lan_port": {"ok": _http_tls("localhost", "127.0.0.1", port_lan, "/healthz") == 200,
                     "addr": f"127.0.0.1:{port_lan}/healthz"},
        "ts": {"ok": None, "addr": "excluded（net 域产物——TS 网络层，调整②）"},
        "et": {"ok": None, "addr": "excluded（net 域产物——ET 网络层，调整②）"},
        "cf": {"ok": None, "addr": "(凭据未决——CF 门未启用)"},
    }


def yaml_dump_meta(meta):
    """零依赖 yaml 序列化（containers 分组嵌套——容器内无 PyYAML；值含特殊字符以引号包裹）。"""
    lines = [f"instance: \"{meta['instance']}\"",
             f"instance_mode: {meta['instance_mode']}",
             f"generated_at: \"{meta['generated_at']}\"",
             "containers:"]
    for g in meta["containers"]:
        lines.append(f"- container: {g['container']}")
        lines.append("  services:")
        for r in g["services"]:
            acc = r.get("access") or {}
            lines += [f"  - container: {r['container']}",
                      f"    service: {r['service']}",
                      f"    port: \"{r['port']}\"",
                      f"    probe_form: \"{r['probe_form']}\"",
                      f"    status: {r['status']}",
                      f"    url: \"{r['url']}\"",
                      f"    probed_at: \"{r['probed_at']}\"",
                      f"    last_ok: \"{r['last_ok']}\"",
                      f"    fail_reason: \"{r['fail_reason']}\"",
                      "    access:",
                      f"      internal_url: \"{acc.get('internal_url', 'excluded（调整②）')}\"",
                      f"      ts_url: \"{acc.get('ts_url', 'excluded（调整②）')}\"",
                      f"      et_url: \"{acc.get('et_url', 'excluded（调整②）')}\""]
    lines.append("excluded:")
    for x in meta["excluded"]:
        lines += [f"- item: {x['item']}", f"  reason: \"{x['reason']}\""]
    lines.append("gates:")
    for k, v in meta["gates"].items():
        lines.append(f"  {k}: {{ok: {v['ok']}, addr: \"{v['addr']}\"}}")
    lines.append("access:")
    for k, v in meta["access"].items():
        lines.append(f"  {k}: \"{v}\"")
    lines.append("endpoints:")
    for k, v in meta["endpoints"].items():
        lines.append(f"  {k}: \"{' '.join(v)}\"" if isinstance(v, list) else f"  {k}: \"{v}\"")
    return "\n".join(lines) + "\n"


def cycle():
    os.makedirs(f"{APP_DATA}/discover", exist_ok=True)
    os.makedirs(f"{APP_DATA}/reports", exist_ok=True)
    os.makedirs(f"{APP_DATA}/report", exist_ok=True)
    gates = probe_gates_lan_only()
    atomic(f"{APP_DATA}/discover/gates-probe.json",
           json.dumps({"ts": now(), "gates": gates}, ensure_ascii=False, indent=2))
    containers = build_containers(INSTANCE)
    static_rows = load_static_rows()
    if static_rows:
        containers.append({"container": "report-static（manual overlay）", "services": [
            {"container": r["container"], "service": r["service"], "port": r.get("port", "\u2014"),
             "probe_form": f"manual\uff08{r.get('probe', 'manual')}\uff09",
             "status": r.get("status", "manual"), "url": "", "probed_at": now(),
             "last_ok": "\u2014", "fail_reason": r.get("note", ""),
             "access": {"internal_url": r.get("net", "\u2014"), "ts_url": "\u2014", "et_url": "\u2014",
                        "lan_urls": ""}} for r in static_rows]})
    proxy_summary = []
    for path_s, upstream, form in (("/dsh/", "devbox-dsh:8081", "http(200)"),
                                   ("/magpie/", "magpie-gw:3430", "http(401 \u900f\u4f20)"),
                                   ("/mcp/", "mcp-gw:80", "http(405/SSE)")):
        code = _http_tls("localhost", "127.0.0.1", 443, path_s)
        proxy_summary.append({"path": path_s, "upstream": upstream, "code": code, "ok": code > 0})
    total = sum(len(g["services"]) for g in containers)
    ready = sum(1 for g in containers for r in g["services"] if r["status"] == "ready")
    meta = {
        "instance": INSTANCE_LABEL,
        "instance_mode": INSTANCE,
        "generated_at": now(),
        "containers": containers,
        "excluded": EXCLUDED,
        "proxy_summary": proxy_summary,
        "gates": gates,
        "access": {k: access_var(k) for k in ("APP_TS_ENTRY", "APP_ET_ENTRY")},
        "endpoints": {"net_page": "/net/", "report": "/report/", "proxies": ["/dsh/", "/magpie/", "/mcp/"]},
    }
    fname = "gateway-app-host-report.yaml" if INSTANCE == "host" else "gateway-app-report.yaml"
    atomic(f"{APP_DATA}/reports/{fname}", yaml_dump_meta(meta))
    atomic(f"{APP_DATA}/report/index.html", rr.render_html(meta))
    print(f"health-probe: {meta['generated_at']} 探测完成（{ready}/{total} ready；containers={len(containers)}；"
          f"excluded={len(EXCLUDED)}；实例={INSTANCE}）", flush=True)


def main():
    if "--once" in sys.argv:
        cycle()
        return
    while True:
        try:
            cycle()
        except Exception as exc:
            print(f"health-probe: 轮异常（继续）: {str(exc)[:120]}", flush=True)
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
