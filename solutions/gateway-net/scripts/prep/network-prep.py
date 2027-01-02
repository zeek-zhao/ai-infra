#!/usr/bin/env python3
"""network-prep —— 三网络门按序核备+状态表（net 域纯网络；任意门异常跳过不阻断，恒 exit 0）。

容器内执行（net-up.sh 经 docker exec 调用）。逐门读取 setup 产物/在线态：
  TS 门=tailscale.json（ok/dns_name/ip4——tailscale-setup 产出）
  ET 门=toml 匹配（dev_name/ipv4）+ tun 绑定核验（SIOCGIFADDR——toml 驱动零写死）
  CF 门=cloudflared.json（ok/tunnel-run/public——cloudflared-setup 产出）
状态表 → NET_REPORT_DIR/network-status.json；LAN 门归 gateway-app 域零涉及。
"""
import json
import os
import re
import socket
import struct
import fcntl

REPORT_DIR = os.environ.get("NET_REPORT_DIR", "/data/reports")
TOML = os.environ.get("EASYTIER_TOML", "/etc/easytier/config.toml")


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
    """按 toml dev_name 匹配 tun 绑定 IP（SIOCGIFADDR ioctl；toml 驱动零写死——精确名优先+tun* 兜底）。"""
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


def read_json(name):
    try:
        with open(os.path.join(REPORT_DIR, name), encoding="utf-8") as fh:
            return json.load(fh) or {}
    except Exception:
        return {}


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


def _proc_alive(name):
    try:
        for pid in os.listdir("/proc"):
            if not pid.isdigit():
                continue
            try:
                with open(f"/proc/{pid}/comm", encoding="utf-8") as fh:
                    if fh.read().strip() == name:
                        return True
            except OSError:
                continue
    except OSError:
        pass
    return False


def gate_cf():
    st = read_json("cloudflared.json")
    if not st:
        return {"gate": "cloudflared", "status": "未就绪", "url": "",
                "reason": "cloudflared.json 未落（凭据待补或 setup 未跑）",
                "hint": "补 CF_EMAIL/CF_API_KEY 后 make reload"}
    if st.get("ok") and st.get("mode") == "tunnel-run":
        if not _proc_alive("cloudflared"):
            return {"gate": "cloudflared", "status": "未就绪", "url": "",
                    "reason": "run 进程未在位（supervisord cloudflared-run 未起或退出）",
                    "hint": "supervisorctl -c supervisord-cloudflared.conf status"}
        return {"gate": "cloudflared", "status": "成功", "url": st.get("public", ""), "reason": "", "hint": ""}
    return {"gate": "cloudflared", "status": "未就绪", "url": "",
            "reason": f"mode={st.get('mode', '?')}", "hint": str(st.get("hint", ""))[:80]}


def main():
    rows = [gate_ts(), gate_et(), gate_cf()]
    os.makedirs(REPORT_DIR, exist_ok=True)
    out = os.path.join(REPORT_DIR, "network-status.json")
    with open(out, "w", encoding="utf-8") as fh:
        json.dump(rows, fh, ensure_ascii=False, indent=2)
    ok_n = sum(1 for r in rows if r["status"] == "成功")
    print(f"network-prep: 状态表已落 {out}（{ok_n}/3 门就绪）", flush=True)
    return 0


if __name__ == "__main__":
    import sys
    sys.exit(main())
