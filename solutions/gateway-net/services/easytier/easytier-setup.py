#!/usr/bin/env python3
"""easytier-setup —— EasyTier toml 核验与报告（net 版：core 由 supervisord 常驻拉起，本脚本零 Popen）。

配置：EASYTIER_TOML（容器内固定 /etc/easytier/config.toml——宿主路径经
EASYTIER_CONFIG_FILE 变量 bind ro 挂载，yaml config_file 改路径挂载跟随）。
核验（toml 驱动零写死）：dev_name/ipv4/dhcp 提取 → easytier.json；
dhcp=false 且无静态 IPv4 → ok=false mode=need-static-ip（报告+问需求方代配，
不擅改 .secrets 凭据资产）；tun 绑定核验归 easytier-check（就绪判据）。
"""
import json
import os
import re
import sys
import time

TOML = os.environ.get("EASYTIER_TOML", "/etc/easytier/config.toml")
REPORT_DIR = os.environ.get("NET_REPORT_DIR", "/data/reports")


def log(msg):
    print("easytier-setup: %s" % msg, flush=True)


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


def write_state(st):
    os.makedirs(REPORT_DIR, exist_ok=True)
    st = dict(st, ts=time.strftime("%Y-%m-%d %H:%M:%S %z"))
    with open(os.path.join(REPORT_DIR, "easytier.json"), "w", encoding="utf-8") as fh:
        json.dump(st, fh, ensure_ascii=False, indent=2)


def main():
    if not os.path.isfile(TOML):
        log(f"toml 未挂载: {TOML}——跳过（组件启用但配置缺失）")
        write_state({"ok": False, "mode": "no-config"})
        return 0
    dev_name = toml_scalar("dev_name") or "tun0"
    dhcp = toml_scalar("dhcp").lower()
    static_ip = toml_static_ip()
    if dhcp == "false" and not static_ip:
        log("dhcp=false 且无静态 IPv4——按流程报告+问需求方目标 IP 代配")
        write_state({"ok": False, "mode": "need-static-ip", "dhcp": dhcp,
                     "dev_name": dev_name})
        return 0
    mode = "static-ip" if dhcp == "false" else "dhcp-auto（固定 IP 需求方提供后改 toml）"
    log(f"toml 核验通过（dhcp={dhcp} mode={mode} 静态IP={static_ip or '自动分配'} dev_name={dev_name}）——core 由 supervisord 常驻拉起，绑定核验归 easytier-check")
    write_state({"ok": True, "mode": mode, "static_ip": static_ip,
                 "dev_name": dev_name,
                 "note": "冲突探测需对端在线（easytier-cli route）——离线由 check 如实标注"})
    return 0


if __name__ == "__main__":
    sys.exit(main())
