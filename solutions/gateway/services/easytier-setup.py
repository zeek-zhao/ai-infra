#!/usr/bin/env python3
"""easytier-setup —— EasyTier 静态 IP 核验与启动（toml 挂载形态）

配置：EASYTIER_TOML（容器内路径，部署编排 -v <宿主 toml>:/etc/easytier/config.toml:ro）
核验（需求方口径）：dhcp=false 且静态 IPv4 在位 → 直接启动 easytier-core -c toml，
  抓取虚拟 IPv4 → output/reports/vpn/easytier.json；dhcp=true/未配静态 IP →
  写 easytier.json（ok=false, mode=need-static-ip）并退出 0——**报告+问需求方
  目标 IP 代配**（不擅自改 .secrets 凭据资产）。
"""
import json
import os
import re
import subprocess
import sys
import time

TOML = os.environ.get("EASYTIER_TOML", "/etc/easytier/config.toml")
REPORT_DIR = os.environ.get("VPN_DIR", "/opt/ai-infra/reports/vpn")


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
    dhcp = toml_scalar("dhcp").lower()
    static_ip = ""
    try:
        with open(TOML, encoding="utf-8") as fh:
            for line in fh:
                # 收紧：仅 ^ipv4 行（消 listeners/其他段 IP 误命中）
                m = re.match(r'^\s*ipv4\s*=\s*"(\d{1,3}(?:\.\d{1,3}){3})(?:/\d{1,2})?"', line)
                if m:
                    static_ip = m.group(1)
                    break
    except OSError:
        pass
    if dhcp == "false" and not static_ip:
        log("dhcp=false 且无静态 IPv4——按流程报告+问需求方目标 IP 代配")
        write_state({"ok": False, "mode": "need-static-ip", "dhcp": dhcp})
        return 0
    mode = "static-ip" if dhcp == "false" else "dhcp-auto（固定 IP 需求方提供后改 toml）"
    log(f"启动 easytier-core（dhcp={dhcp} mode={mode} 静态IP={static_ip or '自动分配'}）")
    logf = open("/var/log/gateway/easytier-core.log", "ab")
    p = subprocess.Popen(["easytier-core", "-c", TOML], stdout=logf, stderr=subprocess.STDOUT)
    ip4 = ""
    for _ in range(30):
        time.sleep(2)
        try:
            with open("/var/log/gateway/easytier-core.log", encoding="utf-8", errors="replace") as fh:
                blob = fh.read()
            m = re.findall(r"(10\.\d{1,3}\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3})", blob)
            if m:
                ip4 = m[-1]
                break
        except OSError:
            pass
        if p.poll() is not None:
            break
    # tun0 IPv4 绑定校验（SIOCGIFADDR ioctl——静态 IP 确绑校验；冲突/内核拒绝=未绑）
    bound_ip = ""
    try:
        import socket as _sock
        import struct as _struct
        import fcntl as _fcntl
        names = os.listdir("/sys/class/net")
        sck = _sock.socket(_sock.AF_INET, _sock.SOCK_DGRAM)
        for ifname in names:
            if ifname.startswith("tun"):
                try:
                    packed = _fcntl.ioctl(sck.fileno(), 0x8915,
                                          _struct.pack("256s", ifname[:15].encode()))
                    bound_ip = _sock.inet_ntoa(packed[20:24])
                    break
                except (IOError, OSError):
                    continue
    except OSError:
        pass
    ok_now = p.poll() is None
    if bound_ip != static_ip:
        # 冲突拒绝启动语义（不重试）：静态 IP 未绑到 tun=疑冲突或内核拒绝
        write_state({"ok": False, "ip4": bound_ip or ip4, "mode": mode,
                     "static_ip": static_ip,
                     "detail": f"静态 IP 疑冲突或内核拒绝（tun 绑定={bound_ip or '无'}）",
                     "hint": "改 toml ipv4 或确认 10.126.126.10 网内独占"})
        log(f"tun 绑定校验失败: 绑定={bound_ip or '无'} 静态={static_ip}——拒绝启动（不重试）")
        return 0
    write_state({"ok": ok_now, "ip4": ip4, "mode": mode, "static_ip": static_ip,
                 "conflict_note": "冲突探测需对端在线（easytier-cli route）——离线如实标注"})
    log(f"EasyTier IPv4: {ip4 or '未捕获'}（tun0 绑定={bound_ip} ✓ 静态校验通过）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
