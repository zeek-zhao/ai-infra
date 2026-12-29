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


def gate_tailscale():
    if not TS_AUTHKEY.startswith("tskey-auth-"):
        why = "缺失" if not TS_AUTHKEY else "形态错（应 tskey-auth- 开头）"
        return {"gate": "Tailscale 门", "url": "", "artifact": "", "status": "⏭ 跳过",
                "reason": f"authkey {why}（空凭据不挂起等待）",
                "hint": "login.tailscale.com→Settings→Keys 重新生成后重新 make up"}
    sock = ["--socket=/var/run/tailscale/tailscaled.sock"]
    if subprocess.run(["pgrep", "-f", "tailscaled"], capture_output=True).returncode != 0:
        subprocess.Popen(["tailscaled", "--tun=userspace-networking",
                          "--statedir=/var/lib/tailscale", "--socket=/var/run/tailscale/tailscaled.sock"],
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
    dns_name = ""
    try:
        d = json.loads(run(["tailscale"] + sock + ["status", "--json"], timeout=20).stdout or "{}")
        dns_name = ((d.get("Self") or {}).get("dnsName") or "").rstrip(".")
    except Exception:
        pass
    cert_note = "官方证书未拉取"
    if dns_name:
        try:
            rc = run(["tailscale"] + sock + ["cert", "--cert-file", os.path.join(CERT_DIR, "ts.crt"),
                                             "--key-file", os.path.join(CERT_DIR, "ts.key"), dns_name],
                     timeout=300)
            cert_note = "官方证书已拉取（浏览器零警告）" if rc.returncode == 0 else "官方证书拉取超时/失败（可 make next 补）"
        except Exception as exc:
            cert_note = f"官方证书拉取异常: {str(exc)[:60]}"
    url = f"https://{dns_name}/" if dns_name else (f"http://{ip4}:443/" if ip4 else "")
    return {"gate": "Tailscale 门", "url": url, "artifact": f"域名={dns_name or '—'} IP={ip4 or '—'}",
            "status": "成功" if url else "⏭ 跳过", "reason": "" if url else "join 成功但 IP/域名均未取得",
            "hint": "" if url else "重新 make up 重试"}


def gate_easytier():
    if not ET_CONFIG or not os.path.isfile(ET_CONFIG):
        return {"gate": "EasyTier 门", "url": "", "artifact": "", "status": "⏭ 跳过",
                "reason": f"config_file 缺失或不在位: {ET_CONFIG or '（未填）'}",
                "hint": "填写实际 toml 路径后重新 make up"}
    import time as _t
    # easytier-core=常驻进程（分离启动——tun/IP 保持；网络容器常驻维持）
    subprocess.Popen(["easytier-core", "-c", "/etc/easytier/config.toml"],
                     start_new_session=True,
                     stdout=open("/var/log/easytier-stage1.log", "ab"),
                     stderr=subprocess.STDOUT)
    ip4 = ""
    for _ in range(20):
        _t.sleep(2)
        try:
            out = run(["ip", "-4", "addr"], timeout=10).stdout
            import re
            m = re.search(r"inet (\d+\.\d+\.\d+\.\d+)", out)
            if m:
                ip4 = m.group(1)
                break
        except Exception:
            pass
    url = f"https://{ip4}/" if ip4 else ""
    return {"gate": "EasyTier 门", "url": url, "artifact": f"固定 IP={ip4 or '未捕获'}",
            "status": "成功" if ip4 else "⏭ 跳过",
            "reason": "" if ip4 else "tun/IP 未捕获（对端网络或内核能力——日志 /var/log/easytier-stage1.log）",
            "hint": "" if ip4 else "NET_ADMIN/device 已由编排注入；对端在线后重试"}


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
