#!/usr/bin/env python3
"""health-probe —— host 模式健康探测循环（60s；范围=app 层服务——需求方调整②口径）。

探测范围：caddy（pid+healthz+TLS 终结手感）/net-discover（pid+名录/页面新鲜度）/NET 页/
三服务反代（/dsh/ /magpie/ /mcp 状态码∈预期集=可达——401=上游鉴权透传）+ttyd ws 抽样。
net 容器与 TS/ET 网络层=excluded（net 域产物——零触碰零探测，报告 excluded[] 如实标注；
caddy 自身 serving 层可测项保留：TLS 终结/healthz）。
产出（原子替换）：discover/gates-probe.json（LAN 实测+TS/ET excluded——NET 页实测列消费）
+reports/gateway-app-<实例>-report.yaml（元数据——schema 对齐 net network-report.yaml）
+report/index.html（inline CSS 六列状态表——对齐 net report-refresh 形态）。
零凭据：healthz 无鉴权/静态页/状态码断言/CERT_NONE。
"""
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

import report_render as rr  # noqa: E402  HTML 渲染（render_html）

APP_DATA = os.environ.get("APP_DATA_DIR", "/mnt/app-data")
NET_DATA = os.environ.get("NET_DATA_DIR", "/mnt/net-data")
INTERVAL = int(os.environ.get("HEALTH_INTERVAL", "60") or 60)
INSTANCE = os.environ.get("NET_MODE", "shared")
INSTANCE_LABEL = {"host": "gateway-app-host（B 实例）", "shared": "gateway-app（A 实例）"}.get(INSTANCE, INSTANCE)
try:
    ACCESS_CFG = json.loads(os.environ.get("HEALTH_ACCESS", "{}") or "{}")
except Exception:
    ACCESS_CFG = {}


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%S%z")


def _probe(host, ip, port, path="/healthz", method="GET", body=None, extra_headers=None):
    """SNI 探针——HTTP 状态码或 0（异常）。"""
    try:
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        s = ctx.wrap_socket(socket.create_connection((ip, int(port)), timeout=6), server_hostname=host)
        head = f"{method} {path} HTTP/1.0\r\nHost: {host}\r\n"
        for k, v in (extra_headers or {}).items():
            head += f"{k}: {v}\r\n"
        if body:
            head += f"Content-Length: {len(body)}\r\n"
        head += "\r\n"
        s.sendall(head.encode() + (body.encode() if body else b""))
        buf = s.recv(256).decode(errors="replace").splitlines()
        s.close()
        return int(buf[0].split()[1]) if buf else 0
    except Exception:
        return 0


def _tls_ok(ip="127.0.0.1", port=443):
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


def build_rows():
    rows = []
    # caddy：pid+双 healthz+TLS 握手（serving 层——零网络层依赖）
    c_pid = _supervisor_pid("/opt/ai-infra/services/caddy/supervisord-caddy.conf", "caddy")
    h1 = _probe("localhost", "127.0.0.1", 443, "/healthz")
    h2 = _probe("localhost", "127.0.0.1", os.environ.get("LAN_PORT", "8000"), "/healthz")
    tls = _tls_ok()
    ok = bool(c_pid) and h1 == 200 and h2 == 200 and tls
    rows.append(_row("caddy", ok, access_var("APP_LAN_ENTRY"),
                     fail=f"pid={bool(c_pid)} healthz443={h1} healthz{os.environ.get('LAN_PORT', '8000')}={h2} tls={tls}"))
    # net-discover：pid+名录/页面新鲜度
    d_pid = _supervisor_pid("/opt/ai-infra/services/discover/supervisord-discover.conf", "net-discover")
    reg_ok = fresh(f"{APP_DATA}/discover/registry.json")
    page_ok = fresh(f"{APP_DATA}/net-page/index.html")
    ok = bool(d_pid) and reg_ok and page_ok
    rows.append(_row("net-discover", ok, "registry+page",
                     fail=f"pid={bool(d_pid)} registry_fresh={reg_ok} page_fresh={page_ok}"))
    # NET 页：200+区块在位
    code = _probe("localhost", "127.0.0.1", 443, "/net/")
    body_has = False
    try:
        import urllib.request
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        b = urllib.request.urlopen("https://127.0.0.1:443/net/", timeout=6, context=ctx).read()
        body_has = "门状态".encode() in b
    except Exception:
        pass
    rows.append(_row("net-page", code == 200 and body_has, "/net/", fail=f"code={code} 区块={body_has}"))
    # 三服务反代（状态码∈预期集=可达——401=上游鉴权透传）
    c1 = _probe("localhost", "127.0.0.1", 443, "/dsh/")
    rows.append(_row("proxy-devbox", c1 in (200,), "/dsh/", fail=f"code={c1}（预期集 200）"))
    c2 = _probe("localhost", "127.0.0.1", 443, "/magpie/")
    rows.append(_row("proxy-magpie", c2 in (200, 401), "/magpie/", fail=f"code={c2}（预期集 200|401——401=上游鉴权透传）"))
    init = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"health-probe","version":"0.1"}}}'
    c3 = _probe("localhost", "127.0.0.1", 443, "/mcp/jenkins/zeek/mcp", method="POST", body=init,
                extra_headers={"Content-Type": "application/json", "Accept": "application/json, text/event-stream"})
    rows.append(_row("proxy-mcp", c3 in (200, 405), "/mcp/jenkins/zeek/mcp", fail=f"code={c3}（预期集 200|405——405=GET 流端点形态）"))
    # ttyd ws（抽样行——HTTP/1.1 upgrade 101）
    ws = _ws_upgrade()
    rows.append(_row("proxy-ttyd-ws", ws in (101, 200), "/dsh/ttyd/（ws 抽样）",
                     fail=f"upgrade={ws}（预期 101=ws 升级；200=页面形态——caddy↔ttyd 协商竞态如实）"))
    return rows


def _ws_upgrade():
    try:
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        s = ctx.wrap_socket(socket.create_connection(("127.0.0.1", 443), timeout=6), server_hostname="localhost")
        s.sendall(b"GET /dsh/ttyd/ HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                  b"Sec-WebSocket-Key: ZGd3cHJvYmUta2V5LTAxMjM0NTY3OA==\r\nSec-WebSocket-Version: 13\r\n\r\n")
        buf = s.recv(256).decode(errors="replace").splitlines()
        if not buf:
            buf = s.recv(256).decode(errors="replace").splitlines()  # 101 响应慢一拍重取（A 共享栈时序）
        s.close()
        return int(buf[0].split()[1]) if buf else 0  # 101=ws 升级；200=页面形态（caddy↔ttyd upgrade 协商竞态）——判定在调用方预集
    except Exception:
        return 0


def _row(service, ok, url, fail=""):
    return {"service": service, "status": "ready" if ok else "down",
            "url": url, "probed_at": now(), "last_ok": last_ok_mark(service, ok), "fail_reason": "" if ok else fail}


LAST_OK_PATH = os.path.join(APP_DATA, "discover", "health-last-ok.json")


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
        tmp = LAST_OK_PATH + ".tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(data, fh, ensure_ascii=False, indent=2)
        os.replace(tmp, LAST_OK_PATH)
    except Exception:
        pass
    return data[service]


def access_var(key):
    """零硬编码 IP：access 值=配置值或变量键名占位（调整①口径）。"""
    v = ACCESS_CFG.get(key, "")
    return v if v else f"${{{key}}}"


def probe_gates_lan_only():
    """门探针（调整②收窄）：LAN/入口端口实测保留；TS/ET=excluded（net 域产物——零探测）。"""
    port_lan = os.environ.get("LAN_PORT", "8000")
    return {
        "lan": {"ok": _probe("localhost", "127.0.0.1", "443") == 200, "addr": "127.0.0.1:443/healthz"},
        "lan_port": {"ok": _probe("localhost", "127.0.0.1", port_lan) == 200,
                     "addr": f"127.0.0.1:{port_lan}/healthz"},
        "ts": {"ok": None, "addr": "excluded（net 域产物——TS 网络层，调整②）"},
        "et": {"ok": None, "addr": "excluded（net 域产物——ET 网络层，调整②）"},
        "cf": {"ok": None, "addr": "(凭据未决——CF 门未启用)"},
    }


EXCLUDED = [
    {"item": "gateway-net", "reason": "net 域容器——零触碰零探测（调整②）"},
    {"item": "gateway-net-host", "reason": "net 域容器——零触碰零探测（调整②）"},
    {"item": "gate-ts-network", "reason": "TS 网络层可达性=net 域产物——excluded（caddy serving 层 healthz/TLS 保留）"},
    {"item": "gate-et-network", "reason": "ET 网络层可达性=net 域产物——excluded（caddy serving 层 healthz/TLS 保留）"},
]


def atomic(path, text):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.replace(tmp, path)


def yaml_dump_meta(meta):
    """零依赖 yaml 序列化（schema 扁平——容器内无 PyYAML；值含特殊字符以引号包裹）。"""
    lines = [f"instance: \"{meta['instance']}\"",
             f"instance_mode: {meta['instance_mode']}",
             f"generated_at: \"{meta['generated_at']}\"",
             "services:"]
    for r in meta["services"]:
        lines += [f"- service: {r['service']}", f"  status: {r['status']}",
                  f"  url: \"{r['url']}\"", f"  probed_at: \"{r['probed_at']}\"",
                  f"  last_ok: \"{r['last_ok']}\"", f"  fail_reason: \"{r['fail_reason']}\""]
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
    rows = build_rows()
    meta = {
        "instance": INSTANCE_LABEL,
        "instance_mode": INSTANCE,
        "generated_at": now(),
        "services": rows,
        "excluded": EXCLUDED,
        "gates": gates,
        "access": {k: access_var(k) for k in ("APP_LAN_ENTRY", "APP_TS_ENTRY", "APP_ET_ENTRY")},
        "endpoints": {"net_page": "/net/", "report": "/report/", "proxies": ["/dsh/", "/magpie/", "/mcp/"]},
    }
    fname = "gateway-app-host-report.yaml" if INSTANCE == "host" else "gateway-app-report.yaml"
    atomic(f"{APP_DATA}/reports/{fname}", yaml_dump_meta(meta))
    atomic(f"{APP_DATA}/report/index.html", rr.render_html(meta))
    ready = sum(1 for r in rows if r["status"] == "ready")
    print(f"health-probe: {meta['generated_at']} 探测完成（{ready}/{len(rows)} ready；excluded={len(EXCLUDED)}；实例={INSTANCE}）", flush=True)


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
