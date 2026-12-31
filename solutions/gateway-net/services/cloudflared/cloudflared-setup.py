#!/usr/bin/env python3
"""cloudflared-setup —— CF 门 API 程序化配置（net 版：run 由 supervisord 常驻拉起，本脚本零 Popen）。

认证（双形态自动探测，Global Key 双头 / API Token Bearer）：
  X-Auth-Email + X-Auth-Key（Global Key）→6003 自动切 Bearer 重试。
全链：①认证核验 ②zones 核验（hostname 空=自动 vpn.<主 zone>）③tunnel 按名幂等创建
④run token 获取 ⑤DNS CNAME <hostname>→<tunnel-id>.cfargotunnel.com
⑥run token 落卷（CF_CREDS_DIR/tunnel-token 0600）——cloudflared-run 程序
（supervisord 常驻）读 token 文件接力出站连接（零入站端口）。
权限不足 → 报告缺哪个 scope+补权限指引；凭据零入库零回显（仅 env 传导）。
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request

CF_EMAIL = os.environ.get("CF_EMAIL", "")
CF_API_KEY = os.environ.get("CF_API_KEY", "") or os.environ.get("CF_API_TOKEN", "")
CF_HOSTNAME = os.environ.get("CF_HOSTNAME", "").strip()
TUNNEL_NAME = os.environ.get("CF_TUNNEL_NAME", "ai-infra-gateway")
REPORT_DIR = os.environ.get("NET_REPORT_DIR", "/data/reports")
CREDS_DIR = os.environ.get("CF_CREDS_DIR", "/data/cloudflared")
API = "https://api.cloudflare.com/client/v4"

AUTH_MODE = "global-key"


def log(msg):
    print("cloudflared-setup: %s" % msg, flush=True)


def _headers():
    req = urllib.request.Request(API)
    if AUTH_MODE == "api-token":
        req.add_header("Authorization", f"Bearer {CF_API_KEY}")
    else:
        req.add_header("X-Auth-Email", CF_EMAIL)
        req.add_header("X-Auth-Key", CF_API_KEY)
    return req


def api(method, path, body=None):
    data = json.dumps(body).encode() if body else None
    req = urllib.request.Request(API + path, data=data, method=method)
    base = _headers()
    for hk in base.header_items():
        req.add_header(hk[0], hk[1][0])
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
    """双形态探测：Global Key 双头（/user）→6003 自动切 Bearer API Token 重试。"""
    global AUTH_MODE
    st, d = api("GET", "/user")
    res = d.get("result") or {}
    if st == 200 and res.get("id"):
        return True, res
    if st in (400, 403) or any(e.get("code") == 6003 for e in d.get("errors", [])):
        log("Global Key 双头被拒（6003）——自动尝试 Bearer API Token 形态")
        AUTH_MODE = "api-token"
        st, d = api("GET", "/user/tokens/verify")
        res = d.get("result") or {}
        if st == 200 and (res.get("status") == "active" or res.get("id")):
            log("API Token 形态核验通过（Bearer）")
            return True, res
        for e in d.get("errors", [])[:2]:
            log(f"  API errors: {e.get('code')} {e.get('message', '')[:70]}")
    return False, {}


def write_state(st):
    os.makedirs(REPORT_DIR, exist_ok=True)
    st = dict(st, ts=time.strftime("%Y-%m-%d %H:%M:%S %z"), hostname=CF_HOSTNAME)
    with open(os.path.join(REPORT_DIR, "cloudflared.json"), "w", encoding="utf-8") as fh:
        json.dump(st, fh, ensure_ascii=False, indent=2)


def main():
    if not CF_API_KEY:
        log("CF 凭据缺失（CF_API_KEY）——cloudflared 门跳过（如实报告）")
        write_state({"ok": False, "mode": "no-credential"})
        return 0
    if not CF_EMAIL:
        log("CF_EMAIL 空——按 API Token（Bearer）形态先试（Token 守卫路径；如拒则条件跳过）")
    ok, res = detect_auth_mode()
    if not ok:
        log("认证核验失败——两种形态均被拒：Global Key 需 X-Auth-Email+X-Auth-Key 双头 / API Token 需 Bearer——核对 email+key 配对")
        write_state({"ok": False, "mode": "auth-fail"})
        return 0
    log(f"认证核验通过（账户 {str(res.get('id', ''))[:12]}… 形态={AUTH_MODE}）")
    # ② zones 核验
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
    # ③ tunnel 按名幂等创建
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
        res2 = d.get("result") or {}
        tid = res2.get("id", "")
        log(f"tunnel 创建 rc={st}")
        if not tid:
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
        write_state({"ok": False, "mode": "need-permission-dns",
                     "hint": "Zone: DNS Edit"})
        return 0
    # ⑥ run token 落卷（0600）——supervisord cloudflared-run 程序接力常驻
    os.makedirs(CREDS_DIR, exist_ok=True)
    token_path = os.path.join(CREDS_DIR, "tunnel-token")
    with open(token_path, "w", encoding="utf-8") as fh:
        fh.write(tunnel_token)
    os.chmod(token_path, 0o600)
    log(f"run token 已落卷 {token_path}（0600）——cloudflared-run 程序（supervisord 常驻）接力出站连接")
    write_state({"ok": True, "mode": "tunnel-run", "public": f"https://{CF_HOSTNAME}",
                 "note": "run 进程=supervisord cloudflared-run 常驻（token 卷内接力）"})
    return 0


if __name__ == "__main__":
    sys.exit(main())
