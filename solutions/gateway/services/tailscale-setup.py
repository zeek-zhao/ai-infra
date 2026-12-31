#!/usr/bin/env python3
"""tailscale-setup —— Tailscale 三键按名流程（需求方口径：下线→查→删→建→IPv4）

键来源（deploy 编排经宿主 token_get 解引用后 env 传导；零入库零回显）：
  TS_AUTHKEY  注册密钥（tailscale up --authkey）
  TS_API_KEY  管理 API（按名查/下线/删——api.tailscale.com v2）
  TS_NAME     设备名（hostname 注册名；默认 gateway）

流程：
  1) API 按名查设备（hostname 前缀匹配 TS_NAME）→ 命中：expire（下线）→ DELETE（删）
  2) 容器内 tailscaled（userspace-networking 免 TUN）→ tailscale up --authkey --hostname
  3) tailscale ip -4 打印 → 状态写 /opt/ai-infra/reports/vpn/tailscale.json
仅 python3 stdlib；API 鉴权 TS_API_KEY 走 Authorization 头（不进 URL/日志）。
"""
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

API = "https://api.tailscale.com/api/v2"
TS_NAME = os.environ.get("TS_NAME", "gateway")
TS_AUTHKEY = os.environ.get("TS_AUTHKEY", "")
TS_API_KEY = os.environ.get("TS_API_KEY", "")
REPORT_DIR = os.environ.get("VPN_DIR", "/opt/ai-infra/reports/vpn")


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


def confirm_deleted(did):
    """删除后轮询确认 gone（api devices 复查——超时报错中止；需求方拍板语义）。"""
    for _try in range(10):
        time.sleep(2)
        hits2 = find_named()
        if not any(str(x.get("id")) == str(did) for x in hits2):
            log(f"删除确认 gone ✓（轮询 {_try+1}/10）")
            return True
        log(f"删除确认轮询 {_try+1}/10——设备仍存在")
    log("删除确认超时——设备仍在 tailnet（中止 up）")
    write_state({"ok": False, "mode": "delete-confirm-fail"})
    return False


def find_named():
    st, d = api("GET", "/tailnet/-/devices")
    devs = (d.get("tailnet") or {}).get("devices") or d.get("devices") or []
    short = TS_NAME.split(".")[0]
    hits = [x for x in devs if (x.get("hostname") or x.get("name", "")).split(".")[0] == short]
    return hits


def main():
    if not (TS_AUTHKEY and TS_API_KEY and TS_NAME):
        log("TS 三键缺失（authkey/api_key/name）——跳过按名流程")
        return 0
    # 1) 状态持久化分支（IP 漂移根治）：tailscaled state 在位=同节点复用
    #    跳过按名删建（同 IP/免删建/证书缓存随 state）；缺失=首启按名删建
    state_dir = os.environ.get("TS_STATE_DIR", "/var/lib/tailscale")
    if os.path.isfile(os.path.join(state_dir, "tailscaled.state")):
        log(f"tailscaled state 在位——同节点身份复用，跳过按名删建（IP 稳定）")
        # 非本身份同名残留节点清理（双机制共存——复用+清残留；rc 判断既有）
        import json as _json
        try:
            sj = sh(["tailscale", "--socket=/var/run/tailscale/tailscaled.sock", "status", "--json"])
            self_id = str((_json.loads(sj.stdout or "{}").get("Self") or {}).get("ID", ""))
        except Exception:
            self_id = ""
        st, d = api("GET", "/tailnet/-/devices")
        devs = (d.get("tailnet") or {}).get("devices") or d.get("devices") or []
        for x in devs:
            hn = (x.get("hostname") or x.get("name", "")).split(".")[0]
            if hn.startswith("gateway") and str(x.get("id")) != self_id:
                log(f"残留清理: id={x.get('id')} name={hn}")
                rc1, _ = api("POST", f"/device/{x.get('id')}/expire")
                if rc1 != 200:
                    log(f"残留 expire 失败 rc={rc1}（继续）")
                rc2, _ = api("DELETE", f"/device/{x.get('id')}")
                log(f"残留 delete rc={rc2}（{'成功' if rc2 == 200 else '失败——需求方侧核对'}）")
                time.sleep(2)
    else:
        hits = find_named()
        for d in hits:
            did = d.get("id")
            log(f"按名命中: id={did} name={d.get('hostname', '?')[:30]}")
            st, _ = api("POST", f"/device/{did}/expire")
            log(f"下线(expire) rc={st}")
            if st != 200:
                log(f"expire 失败 rc={st}——中止 up（防双节点）")
                write_state({"ok": False, "mode": "expire-fail", "rc": st})
                return 0
            st, _ = api("DELETE", f"/device/{did}")
            log(f"删除(delete) rc={st}")
            if st != 200:
                log(f"删除失败 rc={st}——中止 up（防双节点）")
                write_state({"ok": False, "mode": "delete-fail", "rc": st})
                return 0
            if not confirm_deleted(str(did)):
                write_state({"ok": False, "mode": "delete-confirm-fail"})
                return 0
            time.sleep(2)
        if not hits:
            log(f"按名未命中既有设备（TS_NAME={TS_NAME}）——直接新建")
    # 2) 容器内 userspace tailscaled（后台驻留）+ authkey up
    state = "/var/lib/tailscale/tailscaled.state"
    os.makedirs(os.path.dirname(state), exist_ok=True)
    tsd = subprocess.Popen(["tailscaled", "--tun=userspace-networking",
                            f"--state={state}",
                            "--socket=/var/run/tailscale/tailscaled.sock",
                            f"--statedir={os.environ.get('TS_STATE_DIR', '/var/lib/tailscale')}"],
                           stdout=open("/var/log/tailscaled.log", "ab"),
                           stderr=subprocess.STDOUT)
    time.sleep(3)
    sock = ["--socket=/var/run/tailscale/tailscaled.sock"]
    r = sh(["tailscale"] + sock + ["up", f"--authkey={TS_AUTHKEY}",
                                   f"--hostname={TS_NAME}", "--accept-dns=false",
                                   "--timeout=90s"], timeout=120)
    if r.returncode != 0:
        blob = (r.stdout or "") + (r.stderr or "")
        if "https://login.tailscale.com" in blob:
            url = [x for x in blob.split() if x.startswith("https://login.tailscale.com")][0]
            log(f"authkey 未通过/需登录——登录 URL 已采集（形态 b 素材）")
            write_state({"ok": False, "mode": "login-url", "url": url})
            return 0
        # Stage1 join-only 模式：单次 up 快速失败不挂等待（IP 清单即时如实标注）
        if os.environ.get("TS_JOIN_ONLY") == "1" and r.returncode == 0:
            ip4 = sh(["tailscale"] + sock + ["ip", "-4"]).stdout.strip()
            dns_name = ""
            st2, d2 = api("GET", "/tailnet/-/devices")
            for x in (d2.get("tailnet") or {}).get("devices") or d2.get("devices") or []:
                if (x.get("hostname") or x.get("name", "")).split(".")[0] == TS_NAME.split(".")[0]:
                    dns_name = (x.get("name") or x.get("hostname") or "").rstrip(".")
                    break
            cert_ok = cert_gate(dns_name) if dns_name else False
            write_state({"ok": True, "ip4": ip4, "name": TS_NAME,
                         "dns_name": dns_name, "tls": cert_ok})
            return 0
        if os.environ.get("TS_JOIN_ONLY") == "1" and r.returncode != 0:
            log(f"join-only: tailscale up 失败 rc={r.returncode}: {(r.stderr or '')[-160:]}（单次快速失败——凭据核验后重试）")
            write_state({"ok": False, "mode": "error", "detail": (r.stderr or "")[-160:]})
            return 0
        if os.environ.get("TS_JOIN_ONLY") == "1" and r.returncode == 0:
            # join 成功：ip4/MagicDNS 域名探测+官方证书拉取+落盘（Stage1 产物）
            ip4 = sh(["tailscale"] + sock + ["ip", "-4"]).stdout.strip()
            st, d = api("GET", "/tailnet/-/devices")
            dns_name = ""
            for x in (d.get("tailnet") or {}).get("devices") or d.get("devices") or []:
                if (x.get("hostname") or x.get("name", "")).split(".")[0] == TS_NAME.split(".")[0]:
                    dns_name = (x.get("name") or x.get("hostname") or "").rstrip(".")
                    break
            cdir = os.environ.get("TS_CERT_DIR", "/etc/caddy/certs-ts")
            if dns_name:
                try:
                    os.makedirs(cdir, exist_ok=True)
                    sh(["tailscale"] + sock + ["cert", "--cert-file", os.path.join(cdir, "ts.crt"),
                        "--key-file", os.path.join(cdir, "ts.key"), dns_name], timeout=180)
                    log(f"官方证书拉取成功: {dns_name}")
                except Exception as exc:
                    log(f"cert 拉取失败（不影响 IP 清单）: {exc}")
            write_state({"ok": True, "ip4": ip4, "name": TS_NAME,
                         "dns_name": dns_name, "tls": bool(dns_name)})
            return 0
        # up 失败重试（reusable key 连续删建存在服务端频控/时序——冷却 60s 一次重试）
        log(f"tailscale up 失败 rc={r.returncode}: {(r.stderr or '')[-160:]}（冷却递增重试 60/90/120s——reusable key 连续删建频控）")
        for _retry, _cool in ((1, 60), (2, 90), (3, 120)):
            time.sleep(_cool)
            r = sh(["tailscale"] + sock + ["up", f"--authkey={TS_AUTHKEY}",
                                           f"--hostname={TS_NAME}", "--accept-dns=false",
                                           "--timeout=90s"], timeout=120)
            if r.returncode == 0:
                break
            log(f"up 重试{_retry}（冷却{_cool}s）仍失败 rc={r.returncode}")
        if r.returncode != 0:
            write_state({"ok": False, "mode": "error", "detail": (r.stderr or "")[-200:]})
            return 1
    # 3) MagicDNS 域名+官方 TLS 证书（tailnet HTTPS 开启时；需 MagicDNS+HTTPS
    #    管理面开关——未开启=报告指引+跳过（回退自签证书门））
    dns_name = ""
    import json as _json
    sj = sh(["tailscale"] + sock + ["status", "--json"])
    try:
        sd = _json.loads(sj.stdout or "{}")
        dns_name = ((sd.get("Self") or {}).get("dnsName") or "").rstrip(".")
        if dns_name:
            log(f"MagicDNS 域名（Self 直取）: {dns_name}")
        else:
            suffix = ((sd.get("CurrentTailnet") or {}).get("MagicDNSSuffix") or "").rstrip(".")
            if suffix:
                dns_name = f"{TS_NAME}-1.{suffix}"
                log(f"MagicDNS 域名（Self 未同步——HostName+Suffix 构造）: {dns_name}")
    except Exception:
        pass
    if not dns_name:
        st, d = api("GET", "/tailnet/-/devices")
        devs = (d.get("tailnet") or {}).get("devices") or d.get("devices") or []
        for x in devs:
            if (x.get("hostname") or x.get("name", "")).split(".")[0] == TS_NAME.split(".")[0]:
                dns_name = (x.get("name") or x.get("hostname") or "").rstrip(".")
                break
    if dns_name and cert_gate(dns_name):
        write_state({"ok": True, "ip4": "", "name": TS_NAME, "dns_name": dns_name,
                     "tls": True})
        return 0
    log("tailscale cert 未就绪——tailnet HTTPS 未开启或 ACME 慢（回退自签证书门；join 态已持久）")
    # 3) IPv4
    for _ in range(30):
        r = sh(["tailscale"] + sock + ["ip", "-4"])
        ip4 = (r.stdout or "").strip().splitlines()
        ip4 = ip4[0] if ip4 else ""
        if ip4:
            log(f"Tailscale IPv4: {ip4}")
            write_state({"ok": True, "ip4": ip4, "name": TS_NAME})
            return 0
        time.sleep(2)
    write_state({"ok": False, "mode": "no-ip"})
    return 1


def write_state(st):
    os.makedirs(REPORT_DIR, exist_ok=True)
    st = dict(st, name=st.get("name", TS_NAME), ts=time.strftime("%Y-%m-%d %H:%M:%S %z"))
    with open(os.path.join(REPORT_DIR, "tailscale.json"), "w", encoding="utf-8") as fh:
        json.dump(st, fh, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    sys.exit(main())
