#!/usr/bin/env python3
"""stage1-network.py —— 第一阶段纯网络准备（最小网络容器执行体；无网关服务）。

四门顺序 try/except 全包裹：任意门异常=跳过+原因入状态表，继续其余门；
恒 exit 0。输出=逐项「成功=IP/域名 | 跳过=原因」四行+汇总行（N/4）+
状态表 JSON（/opt/ai-infra/reports/vpn/stage1-status.json——宿主挂载可见）。
容器执行完本脚本即退出（无长驻进程）——Stage2（待需求方定义）再拉起网关本体。
"""
import json
import os
import subprocess
import sys
import time

REPORT_DIR = os.environ.get("VPN_REPORT_DIR", "/opt/ai-infra/reports/vpn")
CERT_DIR = os.environ.get("TS_CERT_DIR", "/etc/caddy/certs-ts")
TS_AUTHKEY = os.environ.get("TS_AUTHKEY", "")
TS_API_KEY = os.environ.get("TS_API_KEY", "")
TS_HOSTNAME = os.environ.get("TS_HOSTNAME", "gateway")
ET_CONFIG = os.environ.get("EASYTIER_CONFIG_FILE", "")
CF_EMAIL = os.environ.get("CF_EMAIL", "")
CF_API_KEY = os.environ.get("CF_API_KEY", "")
CF_HOSTNAME = os.environ.get("CF_HOSTNAME", "")
TABLE_PATH = os.path.join(REPORT_DIR, "stage1-status.json")


def run(args, timeout=240):
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout)


def log(msg):
    print("stage1-network:", msg, flush=True)


def write_gate(name, entry):
    try:
        os.makedirs(REPORT_DIR, exist_ok=True)
        path = os.path.join(REPORT_DIR, name)
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(entry, fh, ensure_ascii=False, indent=2)
    except Exception as exc:
        log(f"状态写盘失败 {name}: {exc}")


def gate_lan():
    lan_ip = ""
    try:
        r = run(["hostname", "-I"], timeout=10)
        lan_ip = (r.stdout or "").split()[0]
    except Exception:
        pass
    port = os.environ.get("LAN_PORT", "8000")
    return {"gate": "LAN 门", "url": f"https://{lan_ip}:{port}/", "artifact": f"宿主 {lan_ip}（映射口 {port}）",
            "status": "成功", "reason": "宿主 LAN 网段（网关本体容器在 Stage2 挂载此网段）", "hint": ""}


def cert_gate(dns_name):
    """官方证书单路径（join-only/全链共用）：在位复用核验；否则拉取（300s 超时）。"""
    cdir = os.environ.get("TS_CERT_DIR", "/etc/caddy/certs-ts")
    crt = os.path.join(cdir, "ts.crt")
    if os.path.isfile(crt):
        try:
            r = run(["openssl", "x509", "-in", crt, "-noout", "-enddate"], timeout=10)
            if r.returncode == 0:
                log(f"官方证书在位复用: {r.stdout.strip()}（随 state 缓存——ACME 重拉成本消除）")
                return True
        except Exception:
            pass
    try:
        rc = run(["tailscale", "--socket=/var/run/tailscale/tailscaled.sock",
                  "cert", "--cert-file", os.path.join(cdir, "ts.crt"),
                  "--key-file", os.path.join(cdir, "ts.key"), dns_name], timeout=300)
        ok = rc.returncode == 0
        log(f"官方证书拉取: {ok}")
        return ok
    except Exception as exc:
        log(f"cert 拉取异常: {str(exc)[:60]}（不影响 join 态呈现）")
        return False

def gate_tailscale():
    state_dir = os.environ.get("TS_STATE_DIR", "/var/lib/tailscale")
    if not TS_AUTHKEY.startswith("tskey-auth-"):
        why = "缺失" if not TS_AUTHKEY else "形态错（应 tskey-auth- 开头）"
        return {"gate": "Tailscale 门", "url": "", "artifact": "", "status": "⏭ 跳过",
                "reason": f"authkey {why}（空凭据不挂起等待）",
                "hint": "login.tailscale.com→Settings→Keys 重新生成后重新 make up"}
    sock = ["--socket=/var/run/tailscale/tailscaled.sock"]
    if subprocess.run(["pgrep", "-f", "tailscaled"], capture_output=True).returncode != 0:
        # host 栈=kernel tun（NET_ADMIN 已注入——TS IP=宿主可达）
        subprocess.Popen(["tailscaled", f"--statedir={state_dir}",
                          "--socket=/var/run/tailscale/tailscaled.sock"],
                         stdout=open("/var/log/tailscaled-stage1.log", "ab"),
                         stderr=subprocess.STDOUT)
        time.sleep(3)
    r = run(["tailscale"] + sock + ["up", f"--authkey={TS_AUTHKEY}",
                                    f"--hostname={TS_HOSTNAME}"], timeout=120)
    if r.returncode != 0:
        return {"gate": "Tailscale 门", "url": "", "artifact": "", "status": "⏭ 跳过",
                "reason": f"join 失败: {(r.stderr or r.stdout or '')[-90:]}",
                "hint": "核对 authkey（login.tailscale.com→Keys）后重新 make up"}
    ip4 = ""
    try:
        ip4 = run(["tailscale"] + sock + ["ip", "-4"], timeout=20).stdout.strip()
    except Exception:
        pass
    ip4 = ""
    ip6 = ""
    dns_name = ""
    try:
        d = json.loads(run(["tailscale"] + sock + ["status", "--json"], timeout=20).stdout or "{}")
        self_node = d.get("Self") or {}
        ts_ips = self_node.get("TailscaleIPs") or ["", ""]
        ip4 = ts_ips[0]
        ip6 = ts_ips[1] if len(ts_ips) > 1 else ""
        if not dns_name:
            # 构造回退：HostName-1 + MagicDNSSuffix（tailscale 分配实际带 -1 编号——cert 拉取 500 实测修正）
            suffix = (d.get("CurrentTailnet") or {}).get("MagicDNSSuffix") or ""
            hn = self_node.get("HostName") or TS_HOSTNAME
            if suffix and hn:
                dns_name = f"{hn}-1.{suffix}"
    except Exception:
        pass
    # cert 单路径：cert_gate（在位复用核验/300s 拉取——join-only/全链共用）
    tls = cert_gate(dns_name) if dns_name else False
    cert_note = "官方证书已拉取（浏览器零警告）" if tls else "官方证书未就绪（回退多 SAN 自签）"
    url = f"https://{dns_name}/" if dns_name else (f"http://{ip4}:443/" if ip4 else "")
    artifact = (f"短名={TS_HOSTNAME} 长名={dns_name or '—'} "
                f"IPv4={ip4 or '—'} IPv6={ip6 or '—'}")
    return {"gate": "Tailscale 门", "url": url, "artifact": artifact,
            "dns_name": dns_name, "tls": tls,
            "status": "成功" if url else "⏭ 跳过", "reason": "" if url else "join 成功但 IP/域名均未取得",
            "hint": "" if url else "重新 make up 重试"}


def _read_ips():
    """容器内全部 IPv4（iproute2 / fib_trie / SIOCGIFADDR ioctl 三级兜底）。"""
    import re
    ips = []
    try:
        out = run(["ip", "-4", "-o", "addr"], timeout=10).stdout
        ips = re.findall(r"inet (\d+\.\d+\.\d+\.\d+)", out)
    except Exception:
        pass
    if not ips:
        try:
            with open("/proc/net/fib_trie", encoding="utf-8") as fh:
                ips = sorted(set(re.findall(r"--(\d+\.\d+\.\d+\.\d+)", fh.read())))
        except Exception:
            pass
    if not ips:
        # ioctl 直读各接口 IPv4（零依赖——tun0 在位即读）
        import socket, struct, fcntl
        try:
            names = os.listdir("/sys/class/net")
        except OSError:
            names = []
        sck = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        for ifname in names:
            try:
                packed = fcntl.ioctl(sck.fileno(), 0x8915,
                                     struct.pack("256s", ifname[:15].encode()))
                ips.append(socket.inet_ntoa(packed[20:24]))
            except (IOError, OSError):
                continue
    return ips


def gate_easytier():
    import time as _t
    if not ET_CONFIG or not os.path.isfile(ET_CONFIG):
        return {"gate": "EasyTier 门", "url": "", "artifact": "", "status": "⏭ 跳过",
                "reason": f"config_file 缺失或不在位: {ET_CONFIG or '（未填）'}",
                "hint": "填写实际 toml 路径后重新 make up"}
    # easytier-core=常驻进程（分离启动——tun/IP 本地立即分配：加载配置即可，对端无关）
    subprocess.Popen(["easytier-core", "-c", "/etc/easytier/config.toml"],
                     start_new_session=True,
                     stdout=open("/var/log/easytier-stage1.log", "ab"),
                     stderr=subprocess.STDOUT)
    # 探针轮询（tun IP 秒级——直至出现或 60s 上限；同容器同 netns=ip/fib_trie 直读）
    ip4 = ""
    deadline = _t.time() + 60
    while _t.time() < deadline:
        for ip in _read_ips():
            if ip.startswith("10.126.126."):
                ip4 = ip
                break
        if ip4:
            break
        _t.sleep(2)
    url = f"https://{ip4}/" if ip4 else ""
    # 本地可达性验证（立即就绪实证——对端无关）
    local_ok = ""
    if ip4:
        try:
            c = run(["curl", "-sk", "-o", "/dev/null", "-w", "%{http_code}",
                     "--max-time", "6", f"https://{ip4}:443/"], timeout=10)
            local_ok = (c.stdout or "").strip()
        except Exception:
            local_ok = ""
    status = "成功" if (ip4 and local_ok.startswith(("2", "3"))) else ("成功（IP 在位，本地探测待复验）" if ip4 else "⏭ 跳过")
    return {"gate": "EasyTier 门", "url": url,
            "artifact": f"固定 IP={ip4 or '未捕获'} 本地可达={local_ok or '—'}",
            "status": status,
            "reason": "" if ip4 else "tun IP 60s 未捕获（/var/log/easytier-stage1.log）",
            "hint": "跨机可达=对端网络在线后其他机器经 EasyTier 网访问此 IP（本地立即可用，对端无关）"}


def _cf_headers(mode):
    if mode == "api-token":
        return {"Authorization": f"Bearer {CF_API_KEY}"}
    return {"X-Auth-Email": CF_EMAIL, "X-Auth-Key": CF_API_KEY}


def cf_api(method, path, body=None):
    import urllib.request
    import urllib.error
    data = json.dumps(body).encode() if body else None
    last = (0, {})
    for mode in ("global-key", "api-token"):
        req = urllib.request.Request("https://api.cloudflare.com/client/v4" + path, data=data, method=method)
        for k, v in _cf_headers(mode).items():
            req.add_header(k, v)
        if body:
            req.add_header("Content-Type", "application/json")
        try:
            resp = urllib.request.urlopen(req, timeout=30)
            return resp.status, json.loads(resp.read().decode())
        except urllib.error.HTTPError as e:
            last = (e.code, json.loads(e.read().decode()))
        except Exception as exc:
            last = (0, {"errors": [{"message": str(exc)[:80]}]})
    return last




def gate_cloudflared():
    import urllib.error
    st, d = cf_api("GET", "/user")
    res = d.get("result") or {}
    if st != 200 or not res.get("id"):
        codes = [e.get("code") for e in d.get("errors", [])]
        return {"gate": "cloudflared 门", "url": "", "artifact": "", "status": "⏭ 跳过",
                "reason": f"双形态认证均被拒（{codes}）——Global Key 需 37hex 双头 / Token 需有效 Bearer",
                "hint": "dash.cloudflare.com→My Profile→API Tokens→Global API Key"}
    st, d = cf_api("GET", "/zones?per_page=50")
    zones = [(z.get("id"), z.get("name")) for z in (d.get("result") or [])]
    if CF_HOSTNAME:
        zone_id = zone_name = ""
        for zid, zname in zones:
            if CF_HOSTNAME == zname or CF_HOSTNAME.endswith("." + zname):
                zone_id, zone_name = zid, zname
                break
        host = CF_HOSTNAME
        if not zone_id:
            return {"gate": "cloudflared 门", "url": "", "artifact": "", "status": "⏭ 跳过",
                    "reason": f"CF_HOSTNAME 未命中 zone（ {[z[1] for z in zones]} ）", "hint": "核对域名归属"}
    else:
        if not zones:
            return {"gate": "cloudflared 门", "url": "", "artifact": "", "status": "⏭ 跳过",
                    "reason": "无可用 zone", "hint": "CF 账号需至少一个 zone"}
        zone_id, zone_name = zones[0]
        host = f"vpn.{zone_name}"
    st, d = cf_api("GET", "/accounts?per_page=5")
    aid = ((d.get("result") or [{}])[0]).get("id", "")
    st, d = cf_api("GET", f"/accounts/{aid}/cfd_tunnel?name=ai-infra-gateway&is_deleted=false")
    tunnels = d.get("result") or []
    if tunnels:
        tid = tunnels[0]["id"]
    else:
        st, d = cf_api("POST", f"/accounts/{aid}/cfd_tunnel",
                       {"name": "ai-infra-gateway", "config_src": "cloudflare"})
        tid = (d.get("result") or {}).get("id", "")
    if not tid:
        return {"gate": "cloudflared 门", "url": "", "artifact": "", "status": "⏭ 跳过",
                "reason": "tunnel 创建失败（缺 Account Tunnel Edit scope）",
                "hint": "Account: Cloudflare Tunnel Edit 权限确认"}
    st, d = cf_api("GET", f"/accounts/{aid}/cfd_tunnel/{tid}/token")
    token = d.get("result") if isinstance(d.get("result"), str) else ""
    body = {"config": {"ingress": [
        {"hostname": host, "service": "http://localhost:443"},
        {"service": "http_status:404"}]}}
    cf_api("PUT", f"/accounts/{aid}/cfd_tunnel/{tid}/configurations", body)
    st, d = cf_api("GET", f"/zones/{zone_id}/dns_records?name={host}")
    recs = d.get("result") or []
    dns_body = {"type": "CNAME", "name": host, "content": f"{tid}.cfargotunnel.com", "proxied": True}
    if recs:
        cf_api("PUT", f"/zones/{zone_id}/dns_records/{recs[0]['id']}", dns_body)
    else:
        cf_api("POST", f"/zones/{zone_id}/dns_records", dns_body)
    url = f"https://{host}/"
    return {"gate": "cloudflared 门", "url": url,
            "artifact": f"tunnel={tid[:12]}… 域名={host}",
            "status": "成功", "reason": "", "hint": ""}


GATES = (("lan", gate_lan), ("tailscale", gate_tailscale),
         ("easytier", gate_easytier), ("cloudflared", gate_cloudflared))


def main():
    table = []
    for name, fn in GATES:
        try:
            entry = fn()
        except Exception as exc:
            entry = {"gate": name, "url": "", "artifact": "", "status": "⏭ 跳过",
                     "reason": f"{type(exc).__name__}: {str(exc)[:80]}（已记录，继续）", "hint": ""}
        table.append(entry)
        # 各门 json 落盘（宿主挂载可见——stage2 TS 站点渲染/既有脚本消费）
        gate_file = {"tailscale": "tailscale.json", "easytier": "easytier.json",
                     "cloudflared": "cloudflared.json"}.get(name)
        if gate_file:
            write_gate(gate_file, entry)
        ok = entry.get("status") == "成功"
        mark = "✓" if ok else "⏭"
        print(f"  {mark} {entry.get('gate')}: {entry.get('url') or '—'}  [{entry.get('status')}]"
              + (f"\n      原因: {entry['reason']}" if entry.get("reason") else "")
              + (f"\n      下一步: {entry['hint']}" if entry.get("hint") else ""), flush=True)
    ok_n = sum(1 for e in table if e.get("status") == "成功")
    print(f"汇总: {ok_n}/{len(table)} 网段就绪（Stage1 恒退出码 0）", flush=True)
    os.makedirs(REPORT_DIR, exist_ok=True)
    with open(TABLE_PATH, "w", encoding="utf-8") as fh:
        json.dump(table, fh, ensure_ascii=False, indent=2)
    # 网络容器常驻维持（ET tun/TS join 状态保持——Stage2 网关本体容器替换时移交）
    print("stage1-network: 状态表已落盘——网络容器保持常驻（网络状态维持；Stage2 部署时替换）", flush=True)
    while True:
        time.sleep(3600)
    return 0


if __name__ == "__main__":
    sys.exit(main())
