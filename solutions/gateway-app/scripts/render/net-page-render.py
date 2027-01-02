#!/usr/bin/env python3
"""net-page-render —— NET 状态页面渲染器：名录+消费卷状态表 → index.html（原子替换）。

容器内执行（net-discover 起始全量/事件触发/周期兜底调用）。
输入=env+产物卷 discover/registry.json+消费卷 reports/network-status.json+模板 net-page.tmpl；
输出=产物卷 net-page/index.html（tmp+rename 原子替换——零半页态）。
区块=门状态（gate/status/url/reason）/TS 节点/ET IP/宿主 LAN IP/网络清单（含零容器网络）/名录明细（含宿主条目）。
"""
import html
import json
import os
import re
import subprocess
import sys
import time

TMPL = os.environ.get("PAGE_TMPL", "/opt/ai-infra/scripts/render/net-page.tmpl")


def cert_san_ips(path):
    """门证书 SAN IP 项（消费产物解析——EASYTIER_IP 双源之二；零 toml 解析）。"""
    try:
        out = subprocess.run(["openssl", "x509", "-in", path, "-noout", "-ext", "subjectAltName"],
                             capture_output=True, text=True).stdout
        return re.findall(r"IP Address:(\d+\.\d+\.\d+\.\d+)", out)
    except Exception:
        return []


def gate_sources(net_data, host_ips):
    """门地址源（皆卷内 net 产出）：TS=旁证 tailscale.json 优先（setup 幂等刷新产物——状态表
    prep 二手汇总可能含兄弟实例旧值）+状态表成功 url 回退；ET=状态表成功 url+证书 SAN IP 项
    排除 LAN 首址推导（cert-gen SAN=LAN 首址+ET 同源规则——零 toml 解析零网段硬编码）。"""
    status = read_json(f"{net_data}/reports/network-status.json") or []
    ts_row = next((r for r in status if r.get("gate") == "Tailscale"), {})
    et_row = next((r for r in status if r.get("gate") == "EasyTier"), {})
    ts_j = read_json(f"{net_data}/reports/tailscale.json")
    ts_host = ""
    if isinstance(ts_j, dict) and ts_j.get("ok") and ts_j.get("dns_name"):
        ts_host = str(ts_j["dns_name"]).strip()
    if not ts_host and ts_row.get("status") == "成功" and ts_row.get("url"):
        ts_host = str(ts_row["url"]).strip()
    et_ip = ""
    if et_row.get("status") == "成功" and et_row.get("url"):
        et_ip = str(et_row["url"]).strip()
    if not et_ip:
        et_j = read_json(f"{net_data}/reports/easytier.json")
        if isinstance(et_j, dict) and et_j.get("ok"):
            first_lan = host_ips[0] if host_ips else ""
            et_ip = next((ip for ip in cert_san_ips(f"{net_data}/certs/gateway-net.crt")
                          if ip != first_lan), "")
    return ts_host, et_ip


def read_json(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except Exception:
        return None


def esc(s):
    return html.escape(str(s if s is not None else ""), quote=True)


def instance_label(net_mode):
    if net_mode == "host":
        return "B（host 消费 gateway-net-host-data——TS gateway-host / ET 10.126.126.12）"
    return "A（shared 消费 gateway-net-data——TS gateway / ET 10.126.126.11）"


def main():
    app_data = os.environ.get("APP_DATA_DIR", "/mnt/app-data")
    net_data = os.environ.get("NET_DATA_DIR", "/mnt/net-data")
    net_mode = os.environ.get("NET_MODE", "shared")
    host_ips = [ip for ip in os.environ.get("HOST_LAN_IPS", "").split() if ip]
    nets_cfg = [n for n in os.environ.get("DISCOVER_NETWORKS", "").split() if n]
    refresh = os.environ.get("NET_PAGE_REFRESH", "60")
    registry = read_json(f"{app_data}/discover/registry.json") or {"containers": []}
    rows = registry.get("containers") or []
    status = read_json(f"{net_data}/reports/network-status.json") or []
    ts_host, et_ip = gate_sources(net_data, host_ips)
    probe = read_json(f"{app_data}/discover/gates-probe.json") or {}
    pgates = probe.get("gates") or {}
    probe_ts = str(probe.get("ts", "")) or "尚未采集"
    try:
        status_ts = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(os.path.getmtime(f"{net_data}/reports/network-status.json")))
    except Exception:
        status_ts = "未知"
    host_rows = [r for r in rows if r.get("name") == "host"]
    container_rows = [r for r in rows if r.get("name") != "host"]
    try:
        sites_cfg = json.loads(os.environ.get("CADDY_SITES", "[]") or "[]")
    except Exception:
        sites_cfg = []
    svc_rows = []
    for s in sites_cfg:
        if not str(s.get("template", "")).strip():
            continue  # 服务卡=模板化服务条目（NET 页职责口径）
        inst_scope = str(s.get("instance", "all")).strip() or "all"
        if inst_scope != "all" and inst_scope != net_mode:
            continue  # 实例隔离——A 页零服务卡（拍板口径）
        p = str(s.get("path", "")).strip() or f"/{s.get('name', '')}"
        svc_rows.append({
            "svc_name": str(s.get("name", "")),
            "svc_link": p if p.endswith("/") else p + "/",
            "svc_desc": str(s.get("description", "")),
        })

    def render_rows(block, key):
        out = []
        if key == "gates":
            sname = {"lan": None, "ts": "Tailscale", "et": "EasyTier", "cf": "cloudflared"}
            for key2, label in (("lan", "LAN（app 域）"), ("ts", "Tailscale"), ("et", "EasyTier"), ("cf", "cloudflared")):
                p = pgates.get(key2) or {}
                srow = next((r for r in status if r.get("gate") == sname[key2]), None) if sname[key2] else None
                if p.get("ok") is True:
                    pcell, pcls = f"● 就绪（{p.get('addr', '')}）", "ok"
                elif p.get("ok") is False:
                    pcell, pcls = f"○ 未达（{p.get('addr', '')}）", "bad"
                elif "excluded" in str(p.get("addr", "")):
                    pcell, pcls = "excluded（net 域产物——调整②口径）", "meta"
                else:
                    pcell, pcls = "—（未启用/未采集）", "meta"
                sst = (srow or {}).get("status", "")
                out.append(block
                           .replace("{{gate}}", esc(label))
                           .replace("{{probe_class}}", pcls)
                           .replace("{{probe_cell}}", pcell)
                           .replace("{{status_class}}", "ok" if sst == "成功" else ("bad" if srow else "meta"))
                           .replace("{{status}}", esc(sst or ("—" if not sname[key2] else "无记录")))
                           .replace("{{reason}}", esc((srow or {}).get("reason", ""))))
        elif key == "nets":
            counts = {n: 0 for n in nets_cfg}
            for r in container_rows:
                net = str(r.get("network", ""))
                counts[net] = counts.get(net, 0) + 1
            for net in sorted(counts):
                out.append(block.replace("{{network}}", esc(net)).replace("{{count}}", str(counts[net])))
        elif key == "containers":
            src = ([{"name": "host（宿主条目）", "network": "host", "ip": " ".join(host_ips), "ports": []}] if host_rows else [])
            src += container_rows
            for r in src:
                ports = r.get("ports") or []
                internal = ", ".join(str(p.get("PrivatePort")) for p in ports
                                     if p.get("Type") == "tcp" and p.get("PrivatePort")) or "—"
                pub = ", ".join(f"{p['PublicPort']}/{p.get('Type')}" for p in ports if p.get("PublicPort")) or "—"
                out.append(block
                           .replace("{{name}}", esc(r.get("name")))
                           .replace("{{network}}", esc(r.get("network")))
                           .replace("{{ip}}", esc(r.get("ip")))
                           .replace("{{internal_ports}}", internal)
                           .replace("{{published}}", pub))
        elif key == "services":
            for r in svc_rows:
                out.append(block
                           .replace("{{svc_name}}", esc(r["svc_name"]))
                           .replace("{{svc_link}}", esc(r["svc_link"]))
                           .replace("{{svc_desc}}", esc(r["svc_desc"])))
        return out

    with open(TMPL, encoding="utf-8") as fh:
        page = fh.read()
    for key in ("gates", "nets", "containers", "services"):
        b = f"<!--BEGIN_ROWS:{key}-->".replace("<!--", "<!--")
        begin = page.find(f"<!--BEGIN_ROWS:{key}-->")
        end = page.find(f"<!--END_ROWS:{key}-->")
        if begin < 0 or end < 0:
            print(f"[net-page-render] 告警 模板缺区块标记 {key}", file=sys.stderr)
            continue
        inner = page[begin + len(f"<!--BEGIN_ROWS:{key}-->"):end]
        page = page[:begin] + "".join(render_rows(inner, key)) + page[end + len(f"<!--END_ROWS:{key}-->"):]

    # 空服务区块整段摘除（A 页零服务卡——实例隔离拍板口径）
    begin = page.find("<!--BEGIN_SECTION:services-->")
    end = page.find("<!--END_SECTION:services-->")
    if begin >= 0 and end >= 0:
        if svc_rows:
            page = (page[:begin] + page[begin + len("<!--BEGIN_SECTION:services-->"):end]
                    + page[end + len("<!--END_SECTION:services-->"):])
        else:
            page = page[:begin] + page[end + len("<!--END_SECTION:services-->"):]

    ts_node = "未就绪（状态表/旁证均无 TS 门地址——certs-ts/凭据就绪后 make reload 刷新）"
    if ts_host:
        ts_node = f"{ts_host}（门地址源=状态表/旁证回退）"
    et_ip_v = et_ip or "未就绪（状态表 EasyTier 行无 url 且证书 SAN 无 ET 项）"
    page = (page.replace("{{INSTANCE_LABEL}}", esc(instance_label(net_mode)))
                .replace("{{GENERATED_AT}}", esc(time.strftime("%Y-%m-%d %H:%M:%S %z")))
                .replace("{{PROBE_TS}}", esc(probe_ts))
                .replace("{{STATUS_TS}}", esc(status_ts))
                .replace("{{TS_NODE}}", esc(ts_node))
                .replace("{{ET_IP}}", esc(et_ip_v))
                .replace("{{HOST_LAN_IPS}}", esc(" ".join(host_ips)) or "—")
                .replace("{{REFRESH_SECS}}", esc(refresh)))
    out_dir = f"{app_data}/net-page"
    os.makedirs(out_dir, exist_ok=True)
    tmp = f"{out_dir}/index.html.tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(page)
    os.replace(tmp, f"{out_dir}/index.html")
    print(f"[net-page-render] 页面渲染完成（实例={net_mode} 门行={len(status)} 名录行={len(rows)} 宿主条目={'有' if host_rows else '无'}）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
