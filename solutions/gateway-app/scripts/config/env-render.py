#!/usr/bin/env python3
"""env-render —— gateway-app.yaml → compose/.env(.host)（双实例参数化；凭据零入库零回显）。

用法: env-render.py <gateway-app.yaml> <out.env> [shared|host]
映射: image→NET_IMAGE；https_host_port→LAN_PORT；
     net_discover.net_mode→NET_MODE（host 实例强制覆写——防同值误配）；
     site_domain→SITE_DOMAIN；net_discover.networks→DISCOVER_NETWORKS（空格分隔）；
     caddy_sites→CADDY_SITES（JSON 序列化——非凭据配置经 env 传导容器内渲染链）；
     HOST_LAN_IPS=宿主 hostname -I 全集（宿主侧采集——两实例同源零探测分歧）；
     net_discover.net_page→NET_PAGE；net_discover.page_refresh_seconds→NET_PAGE_REFRESH。
缺失键=空串/缺省（up 前置校验拦截——零空形态误判）；.env=渲染产物 0600 gitignore。
"""
import json
import os
import socket
import subprocess
import sys

import yaml


def main():
    if len(sys.argv) not in (3, 4):
        print("用法: env-render.py <gateway-app.yaml> <out.env> [shared|host]", file=sys.stderr)
        return 2
    cfg_path, out_path = sys.argv[1], sys.argv[2]
    inst = sys.argv[3] if len(sys.argv) > 3 else "shared"
    if inst not in ("shared", "host"):
        print(f"env-render: 未知实例形态 {inst}（shared|host）", file=sys.stderr)
        return 2
    if not os.path.isfile(cfg_path):
        print(f"env-render: 未找到 {cfg_path}——请 make config 或显式指定 CONFIG_YAML=路径", file=sys.stderr)
        return 1
    with open(cfg_path, encoding="utf-8") as fh:
        cfg = yaml.safe_load(fh) or {}
    nd = cfg.get("net_discover") or {}
    if inst == "host":
        net_mode = "host"  # host 实例强制覆写（同款 net TS_HOSTNAME 强制口径——防同值误配）
    else:
        net_mode = str(nd.get("net_mode", "") or "shared")
    if net_mode not in ("shared", "host"):
        print(f"env-render: net_discover.net_mode 非法: {net_mode}（shared|host）", file=sys.stderr)
        return 1
    nets = nd.get("networks") or []
    sites = cfg.get("caddy_sites") or []
    try:
        lan_ips = subprocess.run(["hostname", "-I"], capture_output=True, text=True).stdout.split()
    except Exception:
        lan_ips = []
    if not lan_ips:
        try:
            lan_ips = [socket.gethostbyname(socket.gethostname())]
        except Exception:
            lan_ips = []
    page = nd.get("net_page", True)
    page_s = "true" if page in (True, "true", "True", 1, "1") else "false"
    try:
        refresh = str(int(nd.get("page_refresh_seconds", 60) or 60))
    except (TypeError, ValueError):
        refresh = "60"
    pairs = [
        ("NET_IMAGE", str(cfg.get("image", "") or "")),
        ("LAN_PORT", str(cfg.get("https_host_port", "") or "8000")),
        ("NET_MODE", net_mode),
        ("SITE_DOMAIN", str(cfg.get("site_domain", "") or "")),
        ("DISCOVER_NETWORKS", " ".join(str(n) for n in nets)),
        ("CADDY_SITES", json.dumps(sites, ensure_ascii=False, separators=(",", ":"))),
        ("HOST_LAN_IPS", " ".join(lan_ips)),
        ("NET_PAGE", page_s),
        ("NET_PAGE_REFRESH", refresh),
        ("HEALTH_REPORT", str(cfg.get("health_report", True) not in (False, "false", "False", 0)).lower()),
        ("HEALTH_INTERVAL", str(int(cfg.get("health_interval", 60) or 60))),
        ("HEALTH_ACCESS", json.dumps(cfg.get("health_report_access") or {}, ensure_ascii=False, separators=(",", ":"))),
        ("NET_DATA_VOLUME", str((cfg.get("net_data_volume") or ("gateway-net-host-data" if inst == "host" else "gateway-net-data")))),
        ("APP_DATA_VOLUME", "gateway-app-host-data" if inst == "host" else "gateway-app-data"),
        ("APP_DATA_DIR", "/mnt/app-data"),
        ("NET_DATA_DIR", "/mnt/net-data"),
    ]
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as fh:
        fh.write("# 由 scripts/config/env-render.py 渲染（gateway-app.yaml 单源）——零手工编辑；gitignore 零入库\n")
        for k, v in pairs:
            fh.write(f"{k}={v}\n")
    os.chmod(out_path, 0o600)
    empty_required = [k for k, v in pairs if k in ("NET_IMAGE", "NET_MODE", "LAN_PORT") and not v]
    if empty_required:
        print(f"env-render: 告警 必需键为空 {empty_required}——up 前置校验将拦截")
    print(f"env-render: {out_path} 渲染完成（{inst}；{len(pairs)} 键；凭据零回显零入库）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
