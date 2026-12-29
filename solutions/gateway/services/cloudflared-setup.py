#!/usr/bin/env python3
"""cloudflared-setup —— cloudflared 门 API 程序化配置（v4.1 Global API Key 双头认证）

认证形态（需求方拍板：CF_KEY=Global API Key）：
  X-Auth-Email: <CF_EMAIL>（.secrets/gateway email_ref 单源引用）
  X-Auth-Key:   <CF_KEY>   （同源 token_ref 引用）
  （替代 Bearer 形态——Bearer 对 Global Key 返回 6003 Invalid request headers 实测根因）

全链（零手动控制台步骤）：
  ① 认证核验 GET /user → ② zones 核验（CF_HOSTNAME 空=自动 vpn.<主 zone>）
  ③ tunnel 创建（名 ai-infra-gateway，不存在则建）→ ④ run token 获取
  ⑤ DNS CNAME <hostname> → <tunnel-id>.cfargotunnel.com → ⑥ cloudflared tunnel
  run --token（出站连接零入站端口）→ 公网域名即门
权限不足 → 报告缺哪个 scope（Account Cloudflare Tunnel Edit / Zone DNS Edit）
+补权限指引；退出 0 等待需求方拍板。

凭据零入库零回显：email/key 仅经 env 传导（deploy 编排宿主 token_get 单源解引用）。
"""
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

CF_EMAIL = os.environ.get("CF_EMAIL", "")
CF_API_KEY = os.environ.get("CF_API_TOKEN", os.environ.get("CF_KEY", ""))
CF_HOSTNAME = os.environ.get("CF_HOSTNAME", "").strip()
TUNNEL_NAME = os.environ.get("CF_TUNNEL_NAME", "ai-infra-gateway")
REPORT_DIR = os.environ.get("VPN_DIR", "/opt/ai-infra/reports/vpn")
API = "https://api.cloudflare.com/client/v4"


def log(msg):
    print("cloudflared-setup: %s" % msg, flush=True)


AUTH_MODE = "global-key"


def _headers():
    """认证头（按探测定的形态：global-key=双头 / api-token=Bearer）。"""
    req = urllib.request.Request(API)
    if AUTH_MODE == "api-token":
        req.add_header("Authorization", f"Bearer {CF_API_KEY}")
    else:
        req.add_header("X-Auth-Email", CF_EMAIL)
        req.add_header("X-Auth-Key", CF_API_KEY)
    return req


def api(method, path, body=None):
    data = json.dumps(body).encode() if body else None
    req = _headers()
    req = urllib.request.Request(API + path, data=data, method=method)
    for hk, hv in (_headers().headers or []):
        req.add_header(hk, hv)
    if body:
        req.add_header("Content-Type", "application/json")
    try:
        r = urllib.request.urlopen(req, timeout=30)
        return r.status, json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read().decode())
    except Exception as e:
        return 0, {"errors": [{"message": str(e)}]}


def detect_auth_mode():
    """双形态探测：Global Key 双头（/user）→6003 自动切 Bearer API Token 重试。

    需求方 api_key 形态不定（Global Key 37hex=双头 / API Token 40+ch=Bearer）——
    两形态各探测一次，命中即锁定 AUTH_MODE（零手动区分）。
    """
    global AUTH_MODE
    st, d = api("GET", "/user")
    res = d.get("result") or {}
    if st == 200 and res.get("id"):
        return True
    if st in (400, 403) or any(e.get("code") == 6003 for e in d.get("errors", [])):
        log("Global Key 双头被拒（6003）——自动尝试 Bearer API Token 形态")
        AUTH_MODE = "api-token"
        st, d = api("GET", "/user/tokens/verify")
        res = d.get("result") or {}
        if st == 200 and (res.get("status") == "active" or res.get("id")):
            log("API Token 形态核验通过（Bearer）")
            return True
        for e in d.get("errors", [])[:2]:
            log(f"  API errors: {e.get('code')} {e.get('message', '')[:70]}")
    return False


def write_state(st):
    os.makedirs(REPORT_DIR, exist_ok=True)
    st = dict(st, ts=time.strftime("%Y-%m-%d %H:%M:%S %z"), hostname=CF_HOSTNAME)
    with open(os.path.join(REPORT_DIR, "cloudflared.json"), "w", encoding="utf-8") as fh:
        json.dump(st, fh, ensure_ascii=False, indent=2)


def main():
    if not (CF_EMAIL and CF_API_KEY):
        log("CF 双头凭据缺失（CF_EMAIL/CF_API_TOKEN）——cloudflared 门跳过")
        write_state({"ok": False, "mode": "no-credential"})
        return 0
    # ① 认证核验（双形态自动探测：Global Key 双头 / API Token Bearer）
    if not detect_auth_mode():
        log("认证核验失败——两种形态均被拒：Global Key 需 37hex（X-Auth-Email+X-Auth-Key 双头）/"
            "API Token 需 40 位+（Bearer）——核对 email+key 配对")
        write_state({"ok": False, "mode": "auth-fail"})
        return 0
    log(f"认证核验通过（账户 {str(res.get('id', ''))[:12]}…）")
    # ② zones 核验（hostname 空=自动 vpn.<主 zone>）
    st, d = api("GET", "/zones?per_page=50")
    zones = [(z.get("id"), z.get("name")) for z in (d.get("result") or [])]
    if CF_HOSTNAME:
        zone_id = zone_name = ""
        for zid, zname in zones:
            if CF_HOSTNAME == zname or CF_HOSTNAME.endswith("." + zname):
                zone_id, zone_name = zid, zname
                break
        if not zone_id:
            log(f"CF_HOSTNAME 未命中 zone（{[z[1] for z in zones]}）——报告待需求方指定")
            write_state({"ok": False, "mode": "zone-miss", "zones": [z[1] for z in zones]})
            return 0
    else:
        if not zones:
            log("无可用 zone——报告待需求方指定域名")
            write_state({"ok": False, "mode": "zone-miss"})
            return 0
        zone_id, zone_name = zones[0]
        CF_HOSTNAME = f"vpn.{zone_name}"
        log(f"hostname 自动推导: {CF_HOSTNAME}（zone={zone_name}）")
    log(f"zone 核验通过: {zone_name}")
    # ③ 账户/tunnel 创建（不存在则建）
    st, d = api("GET", "/accounts?per_page=5")
    aid = ((d.get("result") or [{}])[0]).get("id", "")
    st, d = api("GET", f"/accounts/{aid}/cfd_tunnel?name={TUNNEL_NAME}&is_deleted=false")
    tunnels = d.get("result") or []
    if tunnels:
        tid = tunnels[0]["id"]
        log(f"tunnel 已存在: {TUNNEL_NAME}")
    else:
        st, d = api("POST", f"/accounts/{aid}/cfd_tunnel",
                    {"name": TUNNEL_NAME, "config_src": "cloudflare"})
        res = d.get("result") or {}
        tid = res.get("id", "")
        log(f"tunnel 创建 rc={st}")
        if not tid:
            log("tunnel 创建失败——缺 Account Cloudflare Tunnel Edit scope（报告）")
            write_state({"ok": False, "mode": "need-permission-tunnel",
                         "hint": "Account: Cloudflare Tunnel Edit"})
            return 0
    # ④ run token
    st, d = api("GET", f"/accounts/{aid}/cfd_tunnel/{tid}/token")
    tunnel_token = d.get("result") if isinstance(d.get("result"), str) else ""
    if not tunnel_token:
        log("run token 获取失败——报告")
        write_state({"ok": False, "mode": "need-permission-token"})
        return 0
    # ⑤ DNS CNAME
    st, d = api("GET", f"/zones/{zone_id}/dns_records?name={CF_HOSTNAME}")
    records = d.get("result") or []
    body = {"type": "CNAME", "name": CF_HOSTNAME,
            "content": f"{tid}.cfargotunnel.com", "proxied": True}
    if records:
        st, d = api("PUT", f"/zones/{zone_id}/dns_records/{records[0]['id']}", body)
    else:
        st, d = api("POST", f"/zones/{zone_id}/dns_records", body)
    log(f"DNS CNAME {CF_HOSTNAME} → {tid[:12]}…cfargotunnel.com rc={st}")
    if st != 200:
        log("DNS 配置失败——缺 Zone DNS Edit scope（报告）")
        write_state({"ok": False, "mode": "need-permission-dns",
                     "hint": "Zone: DNS Edit"})
        return 0
    # ⑥ cloudflared tunnel run（出站连接；零入站端口）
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
