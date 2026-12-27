#!/usr/bin/env python3
"""mdns-announce.py —— gateway mDNS 广播器（容器侧广播；宿主机零配置）

公告 gateway.local → 容器 IP（mDNS A 记录）：注册 _ai-infra._tcp.local. 服务，
server=gateway.local. —— avahi 客户端（含宿主 nsswitch mdns4_minimal 通道）缓存
A 记录后 getaddrinfo/avahi-resolve/ping 直接解析。宿主零配置实证依据：
/etc/nsswitch.conf hosts 行含 mdns4_minimal + avahi-daemon active（2026-12-27 实测）。

名字形态：仅 .local 域（mDNS 协议约束——裸名 gateway 不可行，如实注明）。

多名字支持（原生多 ServiceInfo）：
  - MDNS_EXTRA_NAMES 环境变量：空格/逗号分隔的额外主机名（各注册 <名>.local.）
  - --extra-file F：清单文件（每行一个主机名，# 注释），30s 周期热更新
    （route-sync 联动接口预留——route-sync 未来把发现清单写此文件即自动多名字
     公告；本次默认仅 gateway.local，其余方案容器后续各自带广播器或经清单文件，
     设计选择已记录于交付报告）

开关：GATEWAY_MDNS=false → 退出码 0（不广播；supervisor autorestart=unexpected
对正常退出不重启）。zeroconf 缺失（镜像层待 CI）→ 退出码 0 并输出提示。
"""
import os
import socket
import sys
import time

TYPE = "_ai-infra._tcp.local."
EXTRA_POLL_S = 30


def log(msg):
    print("mdns-announce: %s" % msg, flush=True)


def primary_ip():
    """容器主 IP（单网口 bridge 语境=容器 IP；MDNS_IP 可显式覆盖）。"""
    env_ip = os.environ.get("MDNS_IP", "").strip()
    if env_ip:
        return env_ip
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("8.8.8.8", 80))  # 不实际发包——仅取路由源地址
        return s.getsockname()[0]
    finally:
        s.close()


def extra_names_env():
    raw = os.environ.get("MDNS_EXTRA_NAMES", "")
    return [n.strip().removesuffix(".local") for n in raw.replace(",", " ").split() if n.strip()]


def extra_names_file(path):
    if not path or not os.path.isfile(path):
        return []
    out = []
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.split("#", 1)[0].strip()
            if line:
                out.append(line.removesuffix(".local"))
    return out


def main():
    if os.environ.get("GATEWAY_MDNS", "true").strip().lower() == "false":
        log("GATEWAY_MDNS=false——不广播（正常退出）")
        return 0
    try:
        from zeroconf import ServiceInfo, Zeroconf
    except ImportError:
        log("zeroconf 不可得（镜像 pip 层待 CI 重建生效）——跳过广播（正常退出）")
        return 0

    ip = primary_ip()
    port = int(os.environ.get("GW_HTTPS_PORT", "8000"))
    extra_file = ""
    argv = sys.argv[1:]
    if len(argv) >= 2 and argv[0] == "--extra-file":
        extra_file = argv[1]

    names = ["gateway"] + extra_names_env() + extra_names_file(extra_file)
    zc = Zeroconf(interfaces=[ip])
    registered = {}

    def sync(names_now):
        add = [n for n in names_now if n not in registered]
        for n in add:
            info = ServiceInfo(TYPE, "%s.%s" % (n, TYPE), server="%s.local." % n,
                               addresses=[socket.inet_aton(ip)], port=port,
                               properties={"ai-infra": "gateway"})
            try:
                zc.register_service(info)
            except Exception as exc:  # noqa: BLE001 —— 同名实例冲突（如重复容器）不致命
                log("公告 %s.local 失败（%s: %s）——跳过" % (n, type(exc).__name__, exc))
                continue
            registered[n] = info
            log("已公告 %s.local -> %s" % (n, ip))
        for n in [n for n in list(registered) if n not in names_now]:
            zc.unregister_service(registered.pop(n))
            log("已撤公告 %s.local" % n)

    sync(names)
    import signal

    stopping = {"flag": False}
    last_poll = time.time()

    def on_term(_sig, _frm):
        stopping["flag"] = True

    signal.signal(signal.SIGTERM, on_term)
    signal.signal(signal.SIGINT, on_term)
    log("广播常驻（ip=%s 名字=%s）" % (ip, ",".join(n + ".local" for n in names)))
    try:
        while not stopping["flag"]:
            time.sleep(2)
            if extra_file and time.time() - last_poll >= EXTRA_POLL_S:
                last_poll = time.time()
                sync(["gateway"] + extra_names_env() + extra_names_file(extra_file))
    finally:
        for info in registered.values():
            zc.unregister_service(info)
        zc.close()
        log("已停止广播")
    return 0


if __name__ == "__main__":
    sys.exit(main())
