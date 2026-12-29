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
    # 4) 四门可达性（v4：LAN 宿主映射口/ET 固定 IP/TS 短名/CF 域名——容器内自测）
    gates = []
    lan_ip = os.environ.get("LAN_ADDR", "")
    lan_port = os.environ.get("LAN_PORT", "8000")
    gate_probes = []
    if lan_ip:
        gate_probes.append(("局域网门", f"https://{lan_ip}:{lan_port}/"))
    if os.environ.get("EASYTIER_CONFIG_FILE"):
        gate_probes.append(("EasyTier 门（10.126.126.10）", "https://10.126.126.10:443/"))
    try:
        with open("/opt/ai-infra/reports/vpn/tailscale.json", encoding="utf-8") as fh:
            t = json.load(fh)
        if t.get("dns_name"):
            gate_probes.append((f"Tailscale 门（{t['dns_name']}）", f"https://{t['dns_name']}/"))
        elif t.get("ip4"):
            gate_probes.append((f"Tailscale 门（{t['ip4']}）", f"https://{t['ip4']}:443/"))
    except Exception:
        pass
    try:
        with open("/opt/ai-infra/reports/vpn/cloudflared.json", encoding="utf-8") as fh:
            c = json.load(fh)
        if c.get("public"):
            gate_probes.append(("cloudflared 门", c["public"] + "/"))
    except Exception:
        pass
    for gname, gurl in gate_probes:
        try:
            c = subprocess.run(["curl", "-sk", "-o", "/dev/null", "-w", "%{http_code}",
                                "--max-time", "5", gurl], capture_output=True, text=True, timeout=8)
            code = c.stdout.strip()
        except Exception:
            code = ""
        gates.append({"gate": gname, "url": gurl, "http_code": code,
                      "ok": code.startswith(("2", "3"))})
        gates.append({"gate": gname, "url": gurl, "http_code": code,
                      "ok": code.startswith(("2", "3"))})
    reachable = [g for g in gates if g.get("ok")]
    results.append({"check": "四门可达性",
                    "ok": bool(reachable) or not gates,
                    "gates": gates})
    # 5) 证书有效期（自签 825 天+TS 官方 90 天——临期预警）
    for crt in ("/etc/gateway/certs/gateway.crt", "/etc/caddy/certs-ts/ts.crt"):
        if os.path.isfile(crt):
            try:
                c = subprocess.run(["openssl", "x509", "-in", crt, "-noout", "-enddate"],
                                   capture_output=True, text=True, timeout=10)
                results.append({"check": f"证书 {os.path.basename(os.path.dirname(crt))}",
                                "ok": c.returncode == 0, "detail": c.stdout.strip()})
            except Exception as exc:
                results.append({"check": f"证书 {os.path.basename(os.path.dirname(crt))}",
                                "ok": False, "detail": str(exc)})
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


MAX_LOG_BYTES = 5 * 1024 * 1024


def rotate_proc_logs(log_dir="/var/log/gateway", max_bytes=MAX_LOG_BYTES, keep_tail=1024 * 1024):
    """进程日志体积控制（防无限增长）：>max_bytes → 截断保留尾部 keep_tail 字节。"""
    try:
        names = os.listdir(log_dir)
    except OSError:
        return
    for name in names:
        if not name.endswith(".log"):
            continue
        path = os.path.join(log_dir, name)
        try:
            if os.path.getsize(path) <= max_bytes:
                continue
            with open(path, "rb") as fh:
                fh.seek(-keep_tail, os.SEEK_END)
                tail = fh.read()
            tmp = path + ".rotating"
            with open(tmp, "wb") as fh:
                fh.write(b"[rotated %s]\n" % time.strftime("%Y-%m-%d %H:%M:%S").encode())
                fh.write(tail)
            os.replace(tmp, path)
            print(f"selfcheck-reporter: 日志轮转 {name}（>5MB → 保留尾 1MB）", flush=True)
        except OSError as exc:
            print(f"selfcheck-reporter: 轮转 {name} 失败: {exc}", flush=True)


def main():
    log(f"start（零端口周期质检 interval={INTERVAL}s → {REPORT_DIR}）")
    rotate_proc_logs("/var/log/gateway")
    while True:
        try:
            run_once()
            rotate_proc_logs("/var/log/gateway")
        except Exception as exc:
            import traceback
            log(f"质检异常（降级续跑）: {exc}")
            traceback.print_exc()
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
