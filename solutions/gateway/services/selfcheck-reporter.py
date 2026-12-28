#!/usr/bin/env python3
"""selfcheck-reporter —— 统一质检中心 v3（零端口重构）

原 selfcheck-daemon 监听 127.0.0.1:9998 响应 /selfcheck/*（端口暴露面）——
v3 零端口：周期质检 → 报告写 output/reports/selfcheck/（容器内挂载目录），
caddy services/selfcheck 片段以 file_server 直出报告目录（/selfcheck/*），
无任何监听端口。

周期：SELFCHECK_INTERVAL（默认 60s；启动即跑一轮）。
产物：latest.html（固定名，caddy 直出入口）+ selfcheck-<时间戳>.html（历史保留
最近 10 份）+ latest.json。

自检内容：gw_validate（部署声明渲染校验）+ 组件探针 + homepage.* 标签动态发现。
仅 python3 stdlib；docker 交互经 docker.sock HTTP 只读。
"""
import glob
import json
import os
import socket
import subprocess
import time

REPORT_DIR = os.environ.get("SELFCHECK_DIR", "/opt/ai-infra/reports/selfcheck")
INTERVAL = int(os.environ.get("SELFCHECK_INTERVAL", "60"))
KEEP = 10
SOCK = "/var/run/docker.sock"
CLI = "/opt/ai-infra/cli.sh"  # gateway 单一入口（gw_validate；GW_DEPLOY_ROOT 注入）

COMPONENT_PROBES = [
    ("caddy", ["caddy", "version"]),
    ("xray", ["xray", "version"]),
    ("sing-box", ["sing-box", "version"]),
    ("tailscale", ["tailscale", "--version"]),
    ("cloudflared", ["cloudflared", "--version"]),
    ("easytier-core", ["easytier-core", "--version"]),
]


def log(msg):
    print("selfcheck-reporter: %s" % msg, flush=True)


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
    # 1) gw_validate（部署声明渲染产物校验）
    deploy_root = os.environ.get("GW_DEPLOY_ROOT", "")
    decl = os.path.join(deploy_root, "output/state/render/declaration.1.env")
    if deploy_root and os.path.isfile(CLI) and os.path.isfile(decl):
        r = subprocess.run(["/bin/sh", CLI, "gateway", "gw_validate", decl],
                           capture_output=True, text=True, timeout=60)
        results.append({"check": "gw_validate", "ok": r.returncode == 0,
                        "detail": (r.stdout or r.stderr).strip()[-400:]})
    else:
        results.append({"check": "gw_validate", "ok": None, "detail": "部署根未注入（reporter 独立模式）"})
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
<p>报告目录直出（/selfcheck/=本目录浏览；latest=最近一轮）。</p>
<p>三标签（四门通用相对链接）：<a href="/">Home 门户</a> · <a href="/selfcheck/latest.html">质检中心</a> · <a href="/vpn/">VPN 管理</a> · <a href="/logs/">日志</a></p></body></html>"""


def run_once():
    results = run_checks()
    os.makedirs(REPORT_DIR, exist_ok=True)
    html = report_html(results)
    with open(os.path.join(REPORT_DIR, "latest.html"), "w", encoding="utf-8") as fh:
        fh.write(html)
    with open(os.path.join(REPORT_DIR, "latest.json"), "w", encoding="utf-8") as fh:
        json.dump(results, fh, ensure_ascii=False, indent=2)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    with open(os.path.join(REPORT_DIR, f"selfcheck-{stamp}.html"), "w", encoding="utf-8") as fh:
        fh.write(html)
    # 历史保留最近 KEEP 份（latest 固定名不入清理集）
    olds = sorted(glob.glob(os.path.join(REPORT_DIR, "selfcheck-*.html")))
    for old in olds[:-KEEP]:
        try:
            os.remove(old)
        except OSError:
            pass
    log(f"报告落盘 {REPORT_DIR}（{len(results)} 项）")


def main():
    log(f"start（零端口周期质检 interval={INTERVAL}s → {REPORT_DIR}）")
    while True:
        try:
            run_once()
        except Exception as exc:
            import traceback
            log(f"质检异常（降级续跑）: {exc}")
            traceback.print_exc()
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
