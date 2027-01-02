#!/usr/bin/env python3
"""env-render —— gateway-net.yaml → compose/.env（配置单源渲染；凭据零入库零回显）。

用法: env-render.py <gateway-net.yaml> <out.env>
映射: image→NET_IMAGE；components.tailscale→TS_AUTHKEY/TS_API_KEY/TS_HOSTNAME；
     components.easytier.config_file→EASYTIER_CONFIG_FILE；
     components.cloudflared→CF_EMAIL/CF_API_KEY/CF_HOSTNAME。
缺失键=空串（对应门 setup 按 no-credential 如实跳过）；EASYTIER_CONFIG_FILE
缺失=告警（compose :? 语法会在 up 时硬拦截——零空挂载）。
"""
import os
import sys

import yaml


def main():
    if len(sys.argv) not in (3, 4):
        print("用法: env-render.py <gateway-net.yaml> <out.env> [shared|host]", file=sys.stderr)
        return 2
    cfg_path, out_path = sys.argv[1], sys.argv[2]
    inst = sys.argv[3] if len(sys.argv) > 3 else "shared"
    if inst not in ("shared", "host"):
        print(f"env-render: 未知实例形态 {inst}（shared|host）", file=sys.stderr)
        return 2
    sol = os.path.dirname(os.path.abspath(cfg_path))
    if not os.path.isfile(cfg_path):
        print(f"env-render: 未找到 {cfg_path}——请 make config 或显式指定 CONFIG_YAML=路径", file=sys.stderr)
        return 1
    with open(cfg_path, encoding="utf-8") as fh:
        cfg = yaml.safe_load(fh) or {}
    c = cfg.get("components") or {}
    ts = c.get("tailscale") or {}
    et = c.get("easytier") or {}
    cf = c.get("cloudflared") or {}
    rpt = cfg.get("report") or {}
    rpt_host_bind = str(rpt.get("host_bind", "") or "127.0.0.1:18080")
    pairs = [
        ("NET_IMAGE", str(cfg.get("image", "") or "")),
        ("TS_AUTHKEY", str(ts.get("authkey", "") or "")),
        ("TS_API_KEY", str(ts.get("api_key", "") or "")),
        ("TS_HOSTNAME", "gateway-host" if inst == "host" else str(ts.get("hostname", "") or "gateway")),
        ("EASYTIER_CONFIG_FILE", os.path.join(sol, "compose", "et-a.toml" if inst == "shared" else "et-b.toml") if str(et.get("config_file", "") or "") else ""),
        ("CF_EMAIL", str(cf.get("email", "") or "")),
        ("CF_API_KEY", str(cf.get("api_key", "") or "")),
        ("CF_HOSTNAME", str(cf.get("hostname", "") or "")),
        ("REPORT_PORT", "80" if inst == "shared" else (rpt_host_bind.rsplit(":", 1)[1] if ":" in rpt_host_bind else "18080")),
        ("REPORT_BIND_IP", "0.0.0.0" if inst == "shared" else (rpt_host_bind.rsplit(":", 1)[0] if ":" in rpt_host_bind else "127.0.0.1")),
        ("REPORT_INSTANCE", "gateway" if inst == "shared" else "gateway-host"),
    ]
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as fh:
        fh.write("# 由 scripts/config/env-render.py 渲染（gateway-net.yaml 单源）——零手工编辑；gitignore 零入库\n")
        for k, v in pairs:
            fh.write(f"{k}={v}\n")
    os.chmod(out_path, 0o600)
    if not pairs[4][1]:
        print("env-render: 告警 EASYTIER_CONFIG_FILE 空——compose 卷 :? 语法将在 up 时硬拦截（零空挂载）")
    filled = sum(1 for _, v in pairs if v)
    print(f"env-render: {out_path} 渲染完成（{filled}/{len(pairs)} 键有值；凭据零回显零入库）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
