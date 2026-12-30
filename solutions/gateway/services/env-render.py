#!/usr/bin/env python3
"""env-render.py —— gateway.yaml+gw-vars.env → compose/.env（v4.2 对象形态直接解析）。"""
import os
import sys

import yaml

cfg_path, gwvars_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
cfg = yaml.safe_load(open(cfg_path, encoding="utf-8"))
gwvars = {}
try:
    for line in open(gwvars_path, encoding="utf-8"):
        if "=" in line and not line.startswith("#"):
            k, _, v = line.strip().partition("=")
            gwvars[k] = v
except OSError:
    pass
c = cfg.get("components") or {}
# EasyTier IP 单源化：toml ipv4 行解析派生（gate_ip 键退役——toml=唯一事实源）
et_ip = ""
et_src = (c.get("easytier") or {}).get("config_file") or ""
try:
    for line in open(et_src, encoding="utf-8"):
        import re as _re
        m = _re.match(r'^\s*ipv4\s*=\s*"(\d{1,3}(?:\.\d{1,3}){3})(?:/\d{1,2})?"', line)
        if m:
            et_ip = m.group(1)
            break
except OSError:
    pass
lan_port = cfg.get("https_host_port") or "8000"
env = {
    "IMAGE": gwvars.get("IMAGE_REF") or cfg.get("image") or "ghcr.io/ORG/ai-infra/gateway:stable",
    "LAN_PORT": str(lan_port),
    "TS_AUTHKEY": str(c.get("tailscale", {}).get("authkey", "") or ""),
    "TS_API_KEY": str(c.get("tailscale", {}).get("api_key", "") or ""),
    "TS_HOSTNAME": str(c.get("tailscale", {}).get("hostname", "gateway")),
    "EASYTIER_CONFIG_FILE": str(c.get("easytier", {}).get("config_file", "") or ""),
    "CF_EMAIL": str(c.get("cloudflared", {}).get("email", "") or ""),
    "CF_API_KEY": str(c.get("cloudflared", {}).get("api_key", "") or ""),
    "CF_HOSTNAME": str(c.get("cloudflared", {}).get("hostname", "") or ""),
    "EASYTIER_IP": et_ip,
}
with open(out_path, "w", encoding="utf-8") as fh:
    for k, v in env.items():
        fh.write(f"{k}={v}\n")
print(f"[env] compose/.env 渲染完成（{len(env)} 键；凭据零入库）")
