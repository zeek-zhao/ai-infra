#!/usr/bin/env python3
"""report-refresh —— 报告合成循环（60s）：元数据 yaml+HTML 页合成→原子替换（Q1 改进提案①落地形态）。

每轮：三门实时核备（内联实现——零 import 依赖零路径脆弱点）→读 TS/ET setup 产物→
组装元数据（schema 见 docs/report-compose-plan.md §1）→渲染 HTML→原子替换落
/data/report/{network-report.yaml,index.html}→sleep 60。
访问条目（per 实例）：shared=容器 bridge IP:80；host=127.0.0.1:<REPORT_PORT>（env 配置）。
零第三方依赖（yaml 输出=内置最小渲染器；脚本零 import 本仓模块）。
"""
import json
import os
import re
import socket
import struct
import fcntl
import time

REPORT_DIR = os.environ.get("NET_REPORT_DIR", "/data/reports")
OUT_DIR = os.environ.get("REPORT_OUT_DIR", "/data/report")
INTERVAL = int(os.environ.get("REPORT_INTERVAL", "60"))
INSTANCE = os.environ.get("REPORT_INSTANCE", "gateway")
REPORT_PORT = os.environ.get("REPORT_PORT", "80")
REPORT_BIND_IP = os.environ.get("REPORT_BIND_IP", "0.0.0.0")
TOML = os.environ.get("EASYTIER_TOML", "/etc/easytier/config.toml")
SOCK_TS = "/var/run/tailscale/tailscaled.sock"


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%S%z")


def read_json(name):
    try:
        with open(os.path.join(REPORT_DIR, name), encoding="utf-8") as fh:
            return json.load(fh) or {}
    except Exception:
        return {}


def toml_scalar(key):
    try:
        with open(TOML, encoding="utf-8") as fh:
            for line in fh:
                m = re.match(rf"^\s*{re.escape(key)}\s*=\s*\"?([^\"#\n]+)", line)
                if m:
                    return m.group(1).strip()
    except OSError:
        pass
    return ""


def toml_static_ip():
    try:
        with open(TOML, encoding="utf-8") as fh:
            for line in fh:
                m = re.match(r'^\s*ipv4\s*=\s*"(\d{1,3}(?:\.\d{1,3}){3})(?:/\d{1,2})?"', line)
                if m:
                    return m.group(1)
    except OSError:
        pass
    return ""


def tun_bound_ip(dev_name):
    try:
        names = os.listdir("/sys/class/net")
        sck = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        exact = [n for n in names if n == dev_name]
        cands = exact or [n for n in names if n.startswith("tun")]
        for ifname in cands:
            try:
                packed = fcntl.ioctl(sck.fileno(), 0x8915,
                                     struct.pack("256s", ifname[:15].encode()))
                return socket.inet_ntoa(packed[20:24]), ifname
            except (IOError, OSError):
                continue
    except OSError:
        pass
    return "", ""


def container_ip():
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


def gate_ts():
    st = read_json("tailscale.json")
    if not st:
        return {"gate": "Tailscale", "status": "未就绪", "url": "",
                "reason": "tailscale.json 未落（凭据待补或 setup 未跑）",
                "hint": "补 TS_AUTHKEY/TS_API_KEY 后 make reload"}
    if st.get("ok"):
        url = st.get("dns_name") or st.get("ip4") or ""
        return {"gate": "Tailscale", "status": "成功", "url": url, "reason": "", "hint": ""}
    return {"gate": "Tailscale", "status": "未就绪", "url": "",
            "reason": f"mode={st.get('mode', '?')}", "hint": str(st.get("hint", ""))[:80]}


def gate_et():
    dev_name = toml_scalar("dev_name")
    static_ip = toml_static_ip()
    if not os.path.isfile(TOML):
        return {"gate": "EasyTier", "status": "未就绪", "url": "",
                "reason": "toml 未挂载（config_file 未配或路径无效）",
                "hint": "gateway-net.yaml components.easytier.config_file 填宿主 toml 绝对路径"}
    bound, ifname = tun_bound_ip(dev_name)
    if bound:
        ok = (not static_ip) or bound == static_ip
        return {"gate": "EasyTier", "status": "成功" if ok else "未就绪", "url": bound,
                "reason": "" if ok else f"绑定={bound} 静态={static_ip} 疑冲突",
                "hint": "" if ok else "改 toml ipv4 或确认网内独占"}
    return {"gate": "EasyTier", "status": "未就绪", "url": "",
            "reason": f"tun 未绑（dev_name={dev_name or 'tun*'} 静态={static_ip or '自动'}——core 未起/对端离线）",
            "hint": "检查 easytier-core 日志与 toml 对端可达性"}


def gate_cf():
    st = read_json("cloudflared.json")
    if not st:
        return {"gate": "cloudflared", "status": "未就绪", "url": "",
                "reason": "cloudflared.json 未落（凭据待补或 setup 未跑）",
                "hint": "补 CF_EMAIL/CF_API_KEY 后 make reload"}
    if st.get("ok") and st.get("mode") == "tunnel-run":
        alive = False
        try:
            for pid in os.listdir("/proc"):
                if not pid.isdigit():
                    continue
                try:
                    with open(f"/proc/{pid}/comm", encoding="utf-8") as fh:
                        if fh.read().strip() == "cloudflared":
                            alive = True
                            break
                except OSError:
                    continue
        except OSError:
            pass
        if not alive:
            return {"gate": "cloudflared", "status": "未就绪", "url": "",
                    "reason": "run 进程未在位（supervisord cloudflared-run 未起或退出）",
                    "hint": "supervisorctl -c supervisord-cloudflared.conf status"}
        return {"gate": "cloudflared", "status": "成功", "url": st.get("public", ""), "reason": "", "hint": ""}
    return {"gate": "cloudflared", "status": "未就绪", "url": "",
            "reason": f"mode={st.get('mode', '?')}", "hint": str(st.get("hint", ""))[:80]}


def build_meta():
    rows = [gate_ts(), gate_et(), gate_cf()]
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
        "ip4": etj.get("static_ip", "") or tun_bound_ip(etj.get("dev_name", "tun0"))[0],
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
        "generated_at: %s" % q(meta["generated_at"]),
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
