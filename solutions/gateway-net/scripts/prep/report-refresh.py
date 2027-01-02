#!/usr/bin/env python3
"""report-refresh —— 报告合成循环（60s）：元数据 yaml+HTML 页合成→原子替换（Q1 改进提案①落地形态）。

每轮：调 network_prep 三门核备（实时探测——probed_at=本轮时点）→读 TS/ET setup 产物→
组装元数据（schema 见 docs/report-compose-plan.md §1）→渲染 HTML→原子替换落
/data/report/{network-report.yaml,index.html}→sleep 60。
访问条目（per 实例）：shared=容器 bridge IP:80；host=127.0.0.1:<REPORT_PORT>（env 配置）。
零第三方依赖（yaml 输出=内置最小渲染器——镜像内 PyYAML 不做假设）。
"""
import json
import os
import socket
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import network_prep as np  # noqa: E402  三门核备函数复用（实时探测）

REPORT_DIR = os.environ.get("NET_REPORT_DIR", "/data/reports")
OUT_DIR = os.environ.get("REPORT_OUT_DIR", "/data/report")
INTERVAL = int(os.environ.get("REPORT_INTERVAL", "60"))
INSTANCE = os.environ.get("REPORT_INSTANCE", "gateway")
REPORT_PORT = os.environ.get("REPORT_PORT", "80")
REPORT_BIND_IP = os.environ.get("REPORT_BIND_IP", "0.0.0.0")


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%S%z")


def container_ip():
    """容器 bridge IP（outbound getsockname——桥接网 NAT 前的源地址）。"""
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.206.0.2", 53))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return ""


def loopback_ip():
    return "127.0.0.1"


def read_json(name):
    try:
        with open(os.path.join(REPORT_DIR, name), encoding="utf-8") as fh:
            return json.load(fh) or {}
    except Exception:
        return {}


def build_meta():
    rows = [np.gate_ts(), np.gate_et(), np.gate_cf()]
    for r in rows:
        r["probed_at"] = now()
    tsj = read_json("tailscale.json")
    etj = read_json("easytier.json")
    ts = {
        "hostname": INSTANCE,
        "ip4": tsj.get("ip4", ""),
        "dns_name": tsj.get("dns_name", ""),
        "tls": bool(tsj.get("tls")),
    }
    et = {
        "dev_name": etj.get("dev_name", ""),
        "ip4": etj.get("static_ip", ""),
        "mesh_ok": any(r["gate"] == "EasyTier" and r["status"] == "成功" for r in rows),
    }
    if INSTANCE == "gateway":
        access = {"shared": {"host": container_ip(), "port": int(REPORT_PORT)},
                  "host": {"bind": REPORT_BIND_IP, "port": int(REPORT_PORT)},
                  "self": "shared"}
    else:
        access = {"shared": {"host": container_ip(), "port": 80},
                  "host": {"bind": loopback_ip(), "port": int(REPORT_PORT)},
                  "self": "host"}
    return {
        "instance": INSTANCE,
        "generated_at": now(),
        "gates": rows,
        "ts": ts,
        "et": et,
        "registry": [],
        "access": access,
    }


def dump_yaml(meta):
    """内置最小 YAML 渲染（本 schema 专用——零第三方依赖）。"""
    q = lambda v: '"%s"' % str(v)  # noqa: E731
    lines = [
        "instance: %s" % meta["instance"],
        'generated_at: %s' % q(meta["generated_at"]),
        "gates:",
    ]
    for g in meta["gates"]:
        lines.append("  - gate: %s" % g["gate"])
        for k in ("status", "url", "reason", "hint", "probed_at"):
            lines.append("    %s: %s" % (k, q(g.get(k, ""))))
    t, e, a = meta["ts"], meta["et"], meta["access"]
    lines += [
        "ts:",
        "  hostname: %s" % t["hostname"],
        "  ip4: %s" % t["ip4"],
        "  dns_name: %s" % q(t["dns_name"]),
        "  tls: %s" % ("true" if t["tls"] else "false"),
        "et:",
        "  dev_name: %s" % e["dev_name"],
        "  ip4: %s" % e["ip4"],
        "  mesh_ok: %s" % ("true" if e["mesh_ok"] else "false"),
        "registry: []",
        "access:",
        "  shared: {host: %s, port: %d}" % (a["shared"]["host"], a["shared"]["port"]),
        "  host: {bind: %s, port: %d}" % (a["host"]["bind"], a["host"]["port"]),
        "  self: %s" % a["self"],
    ]
    return "\n".join(lines) + "\n"


def render_html(meta):
    rows = meta["gates"]
    tr = "".join(
        "<tr><td>%s</td><td class='%s'>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>"
        % (r["gate"], "ok" if r["status"] == "成功" else "bad", r["status"],
           r.get("url") or "—", r.get("reason") or "—", r.get("hint") or "—", r.get("probed_at"))
        for r in rows
    )
    ok_n = sum(1 for r in rows if r["status"] == "成功")
    a = meta["access"]
    return f"""<!doctype html><html lang="zh"><head><meta charset="utf-8">
<title>gateway-net 报告页 · {meta['instance']}</title><style>
body{{font-family:system-ui,sans-serif;margin:24px;background:#0f172a;color:#e2e8f0}}
h1{{font-size:20px}} h2{{font-size:16px;margin-top:24px}}
table{{border-collapse:collapse;width:100%}} td,th{{border:1px solid #334155;padding:6px 10px;font-size:13px}}
th{{background:#1e293b}} .ok{{color:#4ade80;font-weight:bold}} .bad{{color:#f87171;font-weight:bold}}
.card{{background:#1e293b;border-radius:8px;padding:12px 16px;margin:10px 0;font-size:13px;line-height:1.7}}
small{{color:#94a3b8}}</style></head><body>
<h1>gateway-net 报告页 · {meta['instance']} <small>（合成 {meta['generated_at']} · 60s 自动刷新）</small></h1>
<h2>三门状态（{ok_n}/{len(rows)}）</h2>
<table><tr><th>门</th><th>状态</th><th>地址</th><th>原因</th><th>下一步</th><th>探测时点</th></tr>{tr}</table>
<h2>TS 节点</h2><div class="card">hostname={meta['ts']['hostname']} · ip4={meta['ts']['ip4'] or '—'} · MagicDNS={meta['ts']['dns_name'] or '—'} · 官方证书={'✓' if meta['ts']['tls'] else '未就绪'}</div>
<h2>ET tun</h2><div class="card">dev_name={meta['et']['dev_name']} · ip4={meta['et']['ip4'] or '—'} · mesh={'✓ 互联' if meta['et']['mesh_ok'] else '未互联（对端离线/hub 外部依赖）'}</div>
<h2>访问入口</h2><div class="card">shared={a['shared']} · host={a['host']} · 本报告实例={a['self']}</div>
<small>gateway-net · 纯网络域 · 数据源=实时探测+setup 产物（零凭据内容）</small></body></html>"""


def atomic(path, text):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.replace(tmp, path)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    while True:
        try:
            meta = build_meta()
            atomic(os.path.join(OUT_DIR, "network-report.yaml"), dump_yaml(meta))
            atomic(os.path.join(OUT_DIR, "index.html"), render_html(meta))
            print(f"report-refresh: {meta['generated_at']} 合成完成（实例={INSTANCE}）", flush=True)
        except Exception as exc:
            print(f"report-refresh: 轮异常（继续）: {str(exc)[:120]}", flush=True)
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
