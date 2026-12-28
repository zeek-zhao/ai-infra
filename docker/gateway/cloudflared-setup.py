#!/usr/bin/env python3
"""cloudflared-setup —— cloudflared 门 API 程序化配置（零手动控制台步骤）

凭据/目标（deploy 编排 env 传导；零入库零回显）：
  CF_API_TOKEN   Cloudflare API Token（权限：Account Cloudflare Tunnel Edit +
                 Zone DNS Edit——权限不足=报告缺哪个 scope+补权限指引）
  CF_HOSTNAME    公网域名（需求方指定 zone 下 FQDN）
流程：
  1) token verify → 账户列表 → zone 核验（CF_HOSTNAME 后缀须命中某 zone）
  2) tunnel 创建（名 ai-infra-gateway，不存在则建）
  3) 取 tunnel run token（GET /accounts/{a}/cfd_tunnel/{id}/token）
  4) DNS CNAME <CF_HOSTNAME> → <tunnel-id>.cfargotunnel.com（不存在则建）
  5) cloudflared tunnel run --token <token>（出站连接零入站端口）→ 公网域名即门
凭据形态核验（v4 实测发现）：CF_KEY 现 32 位纯字母数字——Bearer 验证 6003
Invalid request headers=非 CF API Token（形态不符）→ 报告所需凭据/scope+指引，
退出 0（等待需求方补权限或拍板）；JWT 形态=tunnel token→直接 run。
"""
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

CF_API_TOKEN = os.environ.get("CF_API_TOKEN", os.environ.get("CF_KEY", ""))
CF_HOSTNAME = os.environ.get("CF_HOSTNAME", "")
TUNNEL_NAME = os.environ.get("CF_TUNNEL_NAME", "ai-infra-gateway")
REPORT_DIR = os.environ.get("VPN_DIR", "/opt/ai-infra/reports/vpn")
API = "https://api.cloudflare.com/client/v4"


def log(msg):
    print("cloudflared-setup: %s" % msg, flush=True)


def api(method, path, body=None):
    data = json.dumps(body).encode() if body else None
    req = urllib.request.Request(API + path, data=data, method=method)
    req.add_header("Authorization", "Bearer " + CF_API_TOKEN)
    if body:
        req.add_header("Content-Type", "application/json")
    try:
        r = urllib.request.urlopen(req, timeout=30)
        return r.status, json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read().decode())
    except Exception as e:
        return 0, {"errors": [{"message": str(e)}]}


def write_state(st):
    os.makedirs(REPORT_DIR, exist_ok=True)
    st = dict(st, ts=time.strftime("%Y-%m-%d %H:%M:%S %z"), hostname=CF_HOSTNAME)
    with open(os.path.join(REPORT_DIR, "cloudflared.json"), "w", encoding="utf-8") as fh:
        json.dump(st, fh, ensure_ascii=False, indent=2)


def main():
    # 凭据形态核验
    if not CF_API_TOKEN:
        log("CF 凭据缺失——cloudflared 门跳过")
        write_state({"ok": False, "mode": "no-credential"})
        return 0
    if CF_API_TOKEN.count(".") == 2 and len(CF_API_TOKEN) > 100:
        log("CF 凭据=tunnel token（JWT）——直接 run（API 程序化需 API Token）")
        tunnel_token = CF_API_TOKEN
    else:
        st, d = api("GET", "/user/tokens/verify")
        res = d.get("result") or {}
        if st != 200 or res.get("status") != "active":
            log("CF_API_TOKEN 验证失败（6003/形态不符）——报告所需凭据+scope：")
            log("  需求方拍板二选一：a) 补发 API Token（Account: Cloudflare Tunnel Edit；")
            log("     Zone: DNS Edit，作用于公网域名所在 zone） b) 控制台手动建隧道+DNS")
            for e in d.get("errors", [])[:2]:
                log(f"  API errors: {e.get('code')} {e.get('message', '')[:70]}")
            write_state({"ok": False, "mode": "need-api-token",
                         "hint": "Account Cloudflare Tunnel Edit + Zone DNS Edit"})
            return 0
        # zone 核验
        st, d = api("GET", "/zones?per_page=50")
        zones = [(z["id"], z["name"]) for z in (d.get("result") or [])]
        zone_id, zone_name = "", ""
        for zid, zname in zones:
            if CF_HOSTNAME == zname or CF_HOSTNAME.endswith("." + zname):
                zone_id, zone_name = zid, zname
                break
        if not zone_id:
            log(f"CF_HOSTNAME 未命中任何 zone（zones={[z[1] for z in zones]}）——报告待需求方指定")
            write_state({"ok": False, "mode": "zone-miss", "zones": [z[1] for z in zones]})
            return 0
        log(f"zone 核验通过: {zone_name}")
        st, d = api("GET", "/accounts?per_page=5")
        aid = ((d.get("result") or [{}])[0]).get("id", "")
        # tunnel 创建（不存在则建）
        st, d = api("GET", f"/accounts/{aid}/cfd_tunnel?name={TUNNEL_NAME}&is_deleted=false")
        tunnels = d.get("result") or []
        if tunnels:
            tid = tunnels[0]["id"]
            log(f"tunnel 已存在: {TUNNEL_NAME}（{tid[:12]}…）")
        else:
            st, d = api("POST", f"/accounts/{aid}/cfd_tunnel",
                        {"name": TUNNEL_NAME, "config_src": "cloudflare"})
            res = d.get("result") or {}
            tid = res.get("id", "")
            log(f"tunnel 创建 rc={st}（{TUNNEL_NAME}）")
            if not tid:
                log("tunnel 创建失败——缺 Account Tunnel Edit scope（报告）")
                write_state({"ok": False, "mode": "need-permission-tunnel"})
                return 0
        # run token
        st, d = api("GET", f"/accounts/{aid}/cfd_tunnel/{tid}/token")
        tunnel_token = ((d.get("result") or "") if isinstance(d.get("result"), str) else "")
        if not tunnel_token:
            log("tunnel token 获取失败——报告")
            write_state({"ok": False, "mode": "need-permission-token"})
            return 0
        # DNS CNAME 路由
        st, d = api("GET", f"/zones/{zone_id}/dns_records?name={CF_HOSTNAME}")
        exists = bool(d.get("result"))
        body = {"type": "CNAME", "name": CF_HOSTNAME,
                "content": f"{tid}.cfargotunnel.com", "proxied": True}
        if exists:
            rid = d["result"][0]["id"]
            st, d = api("PUT", f"/zones/{zone_id}/dns_records/{rid}", body)
        else:
            st, d = api("POST", f"/zones/{zone_id}/dns_records", body)
        log(f"DNS CNAME {CF_HOSTNAME} → {tid[:12]}…cfargotunnel.com rc={st}")
        if st not in (200,):
            log("DNS 配置失败——缺 Zone DNS Edit scope（报告）")
            write_state({"ok": False, "mode": "need-permission-dns"})
            return 0
    # cloudflared tunnel run（出站连接；零入站端口）
    logf = open("/var/log/gateway/cloudflared.log", "ab")
    p = subprocess.Popen(["cloudflared", "tunnel", "--no-autoupdate", "run",
                          "--token", tunnel_token], stdout=logf, stderr=subprocess.STDOUT)
    time.sleep(5)
    ok = p.poll() is None
    write_state({"ok": ok, "mode": "tunnel-run", "public": f"https://{CF_HOSTNAME}"})
    log(f"cloudflared run {'常驻' if ok else '异常退出'}——公网门 https://{CF_HOSTNAME}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
