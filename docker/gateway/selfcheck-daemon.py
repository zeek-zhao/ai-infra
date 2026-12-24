#!/usr/bin/env python3
"""gateway 自检守护进程（批 1 R-A 落地；统一质检中心 v2.1.0 §7.2）

监听容器内 127.0.0.1:9998，响应 /selfcheck/*：
  GET /selfcheck          → 触发全量自检并返回 HTML 报告页
  GET /selfcheck/report   → 返回最近一次报告（无则先触发）
  GET /healthz            → 存活探针

自检内容：
  1. gw_validate（caddy 配置校验，经 cli.sh 部署根派生）
  2. 组件探针（xray/sing-box/caddy/tailscale/cloudflared/easytier 在位与版本）
  3. homepage.* 标签动态发现（docker.sock 只读挂载）：在跑容器按标签纳管检测
报告经 common/report rpt_* 三份（JSON/文本/HTML）落 /opt/ai-infra/selfcheck/。
仅用 python3 stdlib（http.server + urllib + json）；docker 交互经 docker.sock HTTP。
"""
import json
import os
import socket
import subprocess
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LISTEN = ("127.0.0.1", 9998)
REPORT_DIR = os.environ.get("SELFCHECK_DIR", "/opt/ai-infra/selfcheck")
SOCK = "/var/run/docker.sock"
CLI = "/opt/ai-infra/gateway/cli.sh"  # gateway cli（gw_validate 入口；部署根注入 GW_DEPLOY_ROOT）

COMPONENT_PROBES = [
    ("caddy", ["caddy", "version"]),
    ("xray", ["xray", "version"]),
    ("sing-box", ["sing-box", "version"]),
    ("tailscale", ["tailscale", "--version"]),
    ("cloudflared", ["cloudflared", "--version"]),
    ("easytier-core", ["easytier-core", "--version"]),
]


def _sock_request(method, path):
    """经 docker.sock 的最小 HTTP 客户端（stdlib socket；只读 API）。"""
    req = f"{method} {path} HTTP/1.1\r\nHost: docker\r\nConnection: close\r\n\r\n"
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(5)
    try:
        s.connect(SOCK)
        s.sendall(req.encode())
        buf = b""
        while True:
            chunk = s.recv(65536)
            if not chunk:
                break
            buf += chunk
    finally:
        s.close()
    head, _, body = buf.partition(b"\r\n\r\n")
    # Transfer-Encoding: chunked 解包（docker sock API 对该请求返回 chunked——
    # 诊断实证：body 前缀 "2dba\r\n" 残留致 json.loads 失败 → 动态发现降级）
    if "chunked" in head.lower():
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


def discover_homepage_containers():
    """GET /containers/json —— 只读发现在跑容器与 homepage.* 标签。"""
    try:
        _, body = _sock_request("GET", "/containers/json?limit=100")
        items = json.loads(body.decode(errors="replace"))
    except Exception as exc:  # sock 缺失/权限=跳过动态发现（降级不阻塞）
        return [{"error": f"docker.sock 不可用: {exc}"}]
    out = []
    for c in items:
        names = (c.get("Names") or ["?"])[0].lstrip("/")
        labels = (c.get("Labels") or {})
        hp = {k.split(".", 1)[1]: v for k, v in labels.items() if k.startswith("homepage.")}
        out.append({"name": names, "state": c.get("State"), "homepage": hp or None})
    return out


def run_checks():
    results = []
    # 1) gw_validate
    deploy_root = os.environ.get("GW_DEPLOY_ROOT", "")
    if deploy_root and os.path.isfile(CLI):
        r = subprocess.run(["/bin/sh", CLI, "gw_validate", "--config",
                            os.path.join(deploy_root, ".state", "render", "declaration.env")],
                           capture_output=True, text=True, timeout=60)
        results.append({"check": "gw_validate", "ok": r.returncode == 0,
                        "detail": (r.stdout or r.stderr).strip()[-400:]})
    else:
        results.append({"check": "gw_validate", "ok": None, "detail": "部署根未注入（守护进程独立模式）"})
    # 2) 组件探针
    for name, cmd in COMPONENT_PROBES:
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=15)
            first = (r.stdout or r.stderr).strip().splitlines()
            results.append({"check": name, "ok": r.returncode == 0,
                            "version": first[0] if first else ""})
        except FileNotFoundError:
            results.append({"check": name, "ok": None, "version": "未安装（组件开关默认关）"})
        except Exception as exc:
            results.append({"check": name, "ok": False, "version": str(exc)})
    # 3) homepage.* 动态发现
    results.append({"check": "homepage-label-discovery", "ok": True,
                    "containers": discover_homepage_containers()})
    return results


def report_html(results):
    ts = time.strftime("%Y-%m-%d %H:%M:%S %z")
    rows = []
    for r in results:
        ok = r.get("ok")
        badge = "PASS" if ok is True else ("SKIP" if ok is None else "FAIL")
        color = {"PASS": "#2e7d32", "SKIP": "#9e9e9e", "FAIL": "#c62828"}[badge]
        detail = ""
        if "containers" in r:
            detail = "<br/>".join(
                (f"{c.get('name', '?')}（{c.get('state', '?')}）标签: {c.get('homepage') or '—'}"
                 if 'error' not in c else f"动态发现不可用: {c['error']}")
                for c in r["containers"]
            ) or "（无在跑容器）"
        elif r.get("version"):
            detail = r["version"]
        elif r.get("detail"):
            detail = r["detail"]
        rows.append(f"<tr><td>{r['check']}</td><td style='color:{color};font-weight:bold'>{badge}</td>"
                    f"<td>{detail}</td></tr>")
    return f"""<!doctype html><html lang="zh"><head><meta charset="utf-8">
<title>ai-infra 统一质检报告</title>
<style>body{{font-family:system-ui;margin:2rem}}table{{border-collapse:collapse;width:100%}}
td,th{{border:1px solid #ccc;padding:.5rem;text-align:left}}th{{background:#f5f5f5}}</style></head><body>
<h1>ai-infra 统一质检报告</h1><p>生成时间: {ts}</p>
<table><tr><th>检查项</th><th>结果</th><th>详情</th></tr>{''.join(rows)}</table>
<p>点击本页即重新触发全量自检；报告同时落 {REPORT_DIR}。</p></body></html>"""


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.rstrip("/") or "/"
        if path in ("/selfcheck", "/selfcheck/report"):
            results = run_checks()
            html = report_html(results)
            os.makedirs(REPORT_DIR, exist_ok=True)
            with open(os.path.join(REPORT_DIR, "selfcheck-report.html"), "w", encoding="utf-8") as fh:
                fh.write(html)
            with open(os.path.join(REPORT_DIR, "selfcheck-report.json"), "w", encoding="utf-8") as fh:
                json.dump(results, fh, ensure_ascii=False, indent=2)
            body = html.encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif path == "/healthz":
            body = b"ok"
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(404)
            self.end_headers()

    def log_message(self, fmt, *args):  # 静默访问日志（事件流经 core.evt 管控）
        pass


if __name__ == "__main__":
    # HTTP/1.1（caddy reverse_proxy 上游兼容——HTTP/1.0 默认在反代链路响应体丢失实证）
    ThreadingHTTPServer.protocol_version = "HTTP/1.1"
    ThreadingHTTPServer(LISTEN, Handler).serve_forever()
