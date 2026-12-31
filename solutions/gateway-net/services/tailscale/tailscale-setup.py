#!/usr/bin/env python3
"""tailscale-setup —— TS 三键按名流程（net 版：tailscaled 由 supervisord 托管，本脚本零 Popen）。

键来源（compose env 传导——.env 渲染产物；零入库零回显）：
  TS_AUTHKEY  注册密钥（tailscale up --authkey）
  TS_API_KEY  管理 API（按名查/下线/删）
  TS_NAME     设备名（=TS_HOSTNAME 渲染，默认 gateway）

流程：
  0) 等 supervisord 托管的 tailscaled socket 在位（60s 超时——零自拉守护）
  1) state 在位=同节点身份复用（跳过按名删建；同名残留节点清理）；缺失=按名删建
  2) tailscale up --authkey --hostname（失败冷却重试 60/90/120s——reusable key 频控）
  3) MagicDNS 域名 + 官方证书拉取（ts.crt/ts.key → 卷内 certs-ts 子路径）+ IPv4
状态 → NET_REPORT_DIR/tailscale.json；仅 stdlib；API key 走 Authorization 头零回显。
"""
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

API = "https://api.tailscale.com/api/v2"
SOCK = "/var/run/tailscale/tailscaled.sock"
TS_NAME = os.environ.get("TS_NAME", "gateway")
TS_AUTHKEY = os.environ.get("TS_AUTHKEY", "")
TS_API_KEY = os.environ.get("TS_API_KEY", "")
TS_STATE_DIR = os.environ.get("TS_STATE_DIR", "/data/state/tailscale")
TS_CERT_DIR = os.environ.get("TS_CERT_DIR", "/data/certs-ts")
REPORT_DIR = os.environ.get("NET_REPORT_DIR", "/data/reports")


def log(msg):
    print("tailscale-setup: %s" % msg, flush=True)


def api(method, path, body=None):
    data = json.dumps(body).encode() if body else None
    req = urllib.request.Request(API + path, data=data, method=method)
    req.add_header("Authorization", "Basic "
                   + __import__("base64").b64encode((TS_API_KEY + ":").encode()).decode())
    if body:
        req.add_header("Content-Type", "application/json")
    try:
        r = urllib.request.urlopen(req, timeout=20)
        return r.status, json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read().decode())
    except Exception as e:
        return 0, {"error": str(e)}


def sh(cmd, timeout=120):
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)


def ts(args, timeout=120):
    return sh(["tailscale", f"--socket={SOCK}"] + args, timeout=timeout)


def write_state(st):
    os.makedirs(REPORT_DIR, exist_ok=True)
    st = dict(st, name=st.get("name", TS_NAME), ts=time.strftime("%Y-%m-%d %H:%M:%S %z"))
    with open(os.path.join(REPORT_DIR, "tailscale.json"), "w", encoding="utf-8") as fh:
        json.dump(st, fh, ensure_ascii=False, indent=2)


def wait_socket(seconds=60):
    for _ in range(seconds // 2):
        if os.path.exists(SOCK):
            return True
        time.sleep(2)
    return False


def cert_gate(dns_name):
    """官方证书单路径：在位复用核验；否则拉取（300s 超时）。"""
    crt = os.path.join(TS_CERT_DIR, "ts.crt")
    if os.path.isfile(crt):
        try:
            r = sh(["openssl", "x509", "-in", crt, "-noout", "-enddate"], timeout=10)
            if r.returncode == 0:
                log(f"官方证书在位复用: {r.stdout.strip()}（随 state 缓存——ACME 重拉成本消除）")
                return True
        except Exception:
            pass
    if not dns_name:
        return False
    try:
        os.makedirs(TS_CERT_DIR, exist_ok=True)
        rc = ts(["cert", "--cert-file", os.path.join(TS_CERT_DIR, "ts.crt"),
                 "--key-file", os.path.join(TS_CERT_DIR, "ts.key"), dns_name], timeout=300)
        log(f"官方证书拉取: {rc.returncode == 0}")
        return rc.returncode == 0
    except Exception as exc:
        log(f"cert 拉取异常: {str(exc)[:60]}（不影响 join 态呈现）")
        return False


def confirm_deleted(did):
    """删除后轮询确认 gone（10×2s；超时中止 up——需求方拍板语义）。"""
    for i in range(10):
        time.sleep(2)
        if not any(str(x.get("id")) == str(did) for x in find_named()):
            log(f"删除确认 gone ✓（轮询 {i+1}/10）")
            return True
        log(f"删除确认轮询 {i+1}/10——设备仍存在")
    log("删除确认超时——设备仍在 tailnet（中止 up）")
    write_state({"ok": False, "mode": "delete-confirm-fail"})
    return False


def find_named():
    st, d = api("GET", "/tailnet/-/devices")
    devs = (d.get("tailnet") or {}).get("devices") or d.get("devices") or []
    short = TS_NAME.split(".")[0]
    return [x for x in devs if (x.get("hostname") or x.get("name", "")).split(".")[0] == short]


def dns_name_get():
    sj = ts(["status", "--json"])
    try:
        sd = json.loads(sj.stdout or "{}")
        dns_name = ((sd.get("Self") or {}).get("dnsName") or "").rstrip(".")
        if dns_name:
            log(f"MagicDNS 域名（Self 直取）: {dns_name}")
            return dns_name
        suffix = ((sd.get("CurrentTailnet") or {}).get("MagicDNSSuffix") or "").rstrip(".")
        if suffix:
            dns_name = f"{TS_NAME}-1.{suffix}"
            log(f"MagicDNS 域名（HostName+Suffix 构造）: {dns_name}")
            return dns_name
    except Exception:
        pass
    st, d = api("GET", "/tailnet/-/devices")
    for x in (d.get("tailnet") or {}).get("devices") or d.get("devices") or []:
        if (x.get("hostname") or x.get("name", "")).split(".")[0] == TS_NAME.split(".")[0]:
            return (x.get("name") or x.get("hostname") or "").rstrip(".")
    return ""


def up_with_retry():
    r = ts(["up", f"--authkey={TS_AUTHKEY}", f"--hostname={TS_NAME}",
            "--accept-dns=false", "--timeout=90s"], timeout=120)
    if r.returncode == 0:
        return r
    blob = (r.stdout or "") + (r.stderr or "")
    if "https://login.tailscale.com" in blob:
        log("authkey 未通过/需登录——登录 URL 已采集入库态（不回显）")
        write_state({"ok": False, "mode": "login-url"})
        return r
    log(f"tailscale up 失败 rc={r.returncode}: {(r.stderr or '')[-160:]}（冷却重试 60/90/120s——reusable key 连续删建频控）")
    for i, cool in ((1, 60), (2, 90), (3, 120)):
        time.sleep(cool)
        r = ts(["up", f"--authkey={TS_AUTHKEY}", f"--hostname={TS_NAME}",
                "--accept-dns=false", "--timeout=90s"], timeout=120)
        if r.returncode == 0:
            break
        log(f"up 重试{i}（冷却{cool}s）仍失败 rc={r.returncode}")
    return r


def main():
    if not (TS_AUTHKEY and TS_API_KEY and TS_NAME):
        log("TS 三键缺失（authkey/api_key/name）——跳过（如实报告）")
        write_state({"ok": False, "mode": "no-credential"})
        return 0
    if not wait_socket():
        log("tailscaled socket 60s 未在位（supervisord tailscaled 程序异常）")
        write_state({"ok": False, "mode": "no-daemon"})
        return 0
    # 1) state 在位=身份复用（IP 稳定/证书缓存随 state）；缺失=按名删建
    if os.path.isfile(os.path.join(TS_STATE_DIR, "tailscaled.state")):
        log("tailscaled state 在位——同节点身份复用，跳过按名删建（IP 稳定）")
        try:
            sj = ts(["status", "--json"])
            self_id = str((json.loads(sj.stdout or "{}").get("Self") or {}).get("ID", ""))
        except Exception:
            self_id = ""
        short = TS_NAME.split(".")[0]
        st, d = api("GET", "/tailnet/-/devices")
        for x in (d.get("tailnet") or {}).get("devices") or d.get("devices") or []:
            hn = (x.get("hostname") or x.get("name", "")).split(".")[0]
            if hn.startswith(short) and str(x.get("id")) != self_id:
                log(f"残留清理: id={x.get('id')} name={hn}")
                rc1, _ = api("POST", f"/device/{x.get('id')}/expire")
                rc2, _ = api("DELETE", f"/device/{x.get('id')}")
                log(f"残留 expire rc={rc1} delete rc={rc2}")
                time.sleep(2)
    else:
        hits = find_named()
        for d in hits:
            did = d.get("id")
            log(f"按名命中: id={did} name={d.get('hostname', '?')[:30]}")
            st, _ = api("POST", f"/device/{did}/expire")
            log(f"下线(expire) rc={st}")
            if st != 200:
                write_state({"ok": False, "mode": "expire-fail", "rc": st})
                return 0
            st, _ = api("DELETE", f"/device/{did}")
            log(f"删除(delete) rc={st}")
            if st != 200:
                write_state({"ok": False, "mode": "delete-fail", "rc": st})
                return 0
            if not confirm_deleted(str(did)):
                return 0
            time.sleep(2)
        if not hits:
            log(f"按名未命中既有设备（TS_NAME={TS_NAME}）——直接新建")
    # 2) up（authkey；失败冷却重试）
    r = up_with_retry()
    if r.returncode != 0:
        write_state({"ok": False, "mode": "error", "detail": ((r.stdout or "") + (r.stderr or ""))[-200:]})
        return 1
    # 3) MagicDNS 域名+官方证书+IPv4
    dns_name = dns_name_get()
    cert_ok = cert_gate(dns_name) if dns_name else False
    ip4 = ""
    for _ in range(30):
        ip4 = (ts(["ip", "-4"]).stdout or "").strip().splitlines()
        ip4 = ip4[0] if ip4 else ""
        if ip4:
            break
        time.sleep(2)
    log(f"Tailscale IPv4: {ip4 or '未捕获'}；MagicDNS={dns_name or '未获'}；证书={'✓' if cert_ok else '未就绪（tailnet HTTPS 开关核对）'}")
    write_state({"ok": True, "ip4": ip4, "dns_name": dns_name, "tls": cert_ok})
    return 0


if __name__ == "__main__":
    sys.exit(main())
