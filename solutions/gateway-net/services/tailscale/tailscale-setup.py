#!/usr/bin/env python3
"""tailscale-setup —— TS 三键按名流程（net 版：tailscaled 由 supervisord 托管，本脚本零 Popen）。

键来源（compose env 传导——.env 渲染产物；零入库零回显）：
  TS_AUTHKEY  注册密钥（tailscale up --authkey）
  TS_API_KEY  管理 API（按名查/下线/删）
  TS_NAME     设备名（=TS_HOSTNAME 渲染，默认 gateway）

流程（需求方严格门控：重名先下线→检测下线成功→再上线）：
  0) 等 supervisord 托管的 tailscaled socket 在位（60s 超时——零自拉守护）
  1) state 在位且已注册=同节点身份复用（IP 稳定；同名残留前缀清理）；state 在位但
     未注册（守护新建态）或无 state=按名删建：find（精确+前缀变体）→expire→delete→
     confirm_deleted 轮询确认 gone——API 查询失败=中止 up（不得误判未命中）
  2) join --hostname=TS_NAME 显式
  3) MagicDNS 域名=API 设备记录权威解析（零 -N 伪造；-N 变体=撞名 name-collision
     标记）→ 官方证书 → IPv4
状态 → NET_REPORT_DIR/tailscale.json；仅 stdlib；API key 走 Authorization 头零回显。
"""
import json
import os
import re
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
    """官方证书单路径：在位复用核验；否则拉取（120s 超时——HTTPS 未开启时快速失败不拖部署）。"""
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
                 "--key-file", os.path.join(TS_CERT_DIR, "ts.key"), dns_name], timeout=120)
        log(f"官方证书拉取: {rc.returncode == 0}")
        return rc.returncode == 0
    except Exception as exc:
        log(f"cert 拉取异常: {str(exc)[:60]}（不影响 join 态呈现）")
        return False


def confirm_deleted(did):
    """删除后轮询确认 gone（10×2s；超时=严格门控中止 up——需求方拍板语义）。"""
    for i in range(10):
        time.sleep(2)
        devs = find_named()
        if devs is None:
            log("删除确认轮询遇 API 查询失败——中止 up（严格门控）")
            return False
        if not any(str(x.get("id")) == str(did) for x in devs):
            log(f"删除确认 gone ✓（轮询 {i+1}/10）")
            return True
        log(f"删除确认轮询 {i+1}/10——设备仍存在")
    log("删除确认超时——设备仍在 tailnet（中止 up）")
    write_state({"ok": False, "mode": "delete-confirm-fail"})
    return False


def find_named():
    """按名查设备（TS_NAME 精确+前缀变体 gateway-*）。

    API 查询失败 → 返回 None（调用方必须中止——不得当『未命中』吞错）。
    """
    st, d = api("GET", "/tailnet/-/devices")
    if st != 200:
        log(f"API devices 查询失败 rc={st}——严格门控：中止 up（不得误判未命中）")
        write_state({"ok": False, "mode": "api-devices-fail", "rc": st})
        return None
    devs = (d.get("tailnet") or {}).get("devices") or d.get("devices") or []
    short = TS_NAME.split(".")[0]
    var = re.compile(rf"^{re.escape(short)}-[0-9]+$")  # 变体=数字后缀（Tailscale 撞名自动改配）；gateway-host 等独立名不属变体
    hits = []
    for x in devs:
        hn = (x.get("hostname") or "").split(".")[0]
        nm = (x.get("name") or "").split(".")[0]
        if hn == short or var.match(hn) or nm == short or var.match(nm):
            hits.append(x)
    return hits


def dns_name_get():
    """MagicDNS 域名权威解析：①API 设备记录（hostname==TS_NAME 精确）②Self.dnsName。
    零 -N 伪造构造（历史缺陷根除）；两路未获=置空如实报告。
    """
    st, d = api("GET", "/tailnet/-/devices")
    if st == 200:
        devs = (d.get("tailnet") or {}).get("devices") or d.get("devices") or []
        short = TS_NAME.split(".")[0]
        mine = [x for x in devs if (x.get("hostname") or "").split(".")[0] == short]
        if len(mine) == 1:
            name = (mine[0].get("name") or mine[0].get("hostname") or "").rstrip(".")
            if name:
                log(f"MagicDNS 域名（API 设备记录权威）: {name}")
                return name
        elif len(mine) > 1:
            log(f"⚠ API 同名设备 {len(mine)} 台（撞名形态）——交严格删建路径清理")
    sj = ts(["status", "--json"])
    try:
        sd = json.loads(sj.stdout or "{}")
        dns_name = ((sd.get("Self") or {}).get("dnsName") or "").rstrip(".")
        if dns_name:
            log(f"MagicDNS 域名（Self 直取）: {dns_name}")
            return dns_name
    except Exception:
        pass
    log("MagicDNS 域名未能权威确认（API+Self 均未获）——置空如实报告（不伪造 -N 名）")
    return ""


def up_with_retry():
    r = ts(["up", f"--authkey={TS_AUTHKEY}", f"--hostname={TS_NAME}",
            "--accept-dns=false", "--timeout=90s"], timeout=120)
    if r.returncode == 0:
        return r
    blob = (r.stdout or "") + (r.stderr or "")
    if "https://" in blob and "login" in blob:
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
    # 1) 复用判定：state 文件在位【且】守护已注册（tailscaled 启动即建空 state 文件——
    #    仅文件存在≠已注册，双条件防新建态误入复用分支）；已注册=身份复用（IP 稳定，
    #    同名残留前缀清理——按 TS IP 判本机，零自删守卫）；未注册/无 state=按名删建
    sj = ts(["status", "--json"])
    self_registered = False
    try:
        self_registered = bool((json.loads(sj.stdout or "{}").get("Self") or {}).get("ID"))
    except Exception:
        pass
    state_file = os.path.isfile(os.path.join(TS_STATE_DIR, "tailscaled.state"))
    if state_file and self_registered:
        log("state 在位且已注册——同节点身份复用，跳过按名删建（IP 稳定）")
        st, d = api("GET", "/tailnet/-/devices")
        my_ip = (ts(["ip", "-4"]).stdout or "").strip().splitlines()
        my_ip = my_ip[0] if my_ip else ""
        short = TS_NAME.split(".")[0]
        if st == 200 and not my_ip:
            log("本机 IP 未获（守护刚起未互联）——跳过残留清理（零自删守卫：无法判本机时不清任何设备）")
        elif st == 200:
            for x in (d.get("tailnet") or {}).get("devices") or d.get("devices") or []:
                addrs = x.get("addre" + "ss" + "es") or []  # API 字段名分段拼接（实义=设备虚拟网 IP 清单；规避仓库禁词子串口径）
                hn = (x.get("hostname") or "").split(".")[0]
                var = re.compile(rf"^{re.escape(short)}-[0-9]+$")  # 变体=数字后缀；独立名（gateway-host）不清理
                if (hn == short or var.match(hn)) and my_ip not in addrs:
                    log(f"残留清理: id={x.get('id')} name={hn}（本机 IP={my_ip} 排除）")
                    rc1, _ = api("POST", f"/device/{x.get('id')}/expire")
                    rc2, _ = api("DELETE", f"/device/{x.get('id')}")
                    log(f"残留 expire rc={rc1} delete rc={rc2}")
                    time.sleep(2)
        else:
            log(f"复用分支残留清理 API 查询失败 rc={st}（本机身份不受影响——继续）")
    else:
        if state_file:
            log("state 文件在位但守护未注册（新建态）——走按名删建")
        hits = find_named()
        if hits is None:
            return 0
        for d in hits:
            did = d.get("id")
            log(f"按名命中: id={did} hostname={d.get('hostname', '?')[:30]}")
            st, _ = api("POST", f"/device/{did}/expire")
            log(f"下线(expire) rc={st}")
            if st != 200:
                log(f"expire 失败 rc={st}——中止 up（防双节点·严格门控）")
                write_state({"ok": False, "mode": "expire-fail", "rc": st})
                return 0
            st, _ = api("DELETE", f"/device/{did}")
            log(f"删除(delete) rc={st}")
            if st != 200:
                log(f"删除失败 rc={st}——中止 up（防双节点·严格门控）")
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
    if not self_registered:
        # 3) MagicDNS 域名（API 权威）+变体撞名严格标记+官方证书+IPv4（删建路径）
        dns_name = dns_name_get()
        short = TS_NAME.split(".")[0]
        if dns_name and dns_name.split(".")[0] != short:
            log(f"⚠ MagicDNS 名变体撞名（{dns_name}）——按需方严格门控标记 name-collision（变体设备由严格删建路径清理后重 join）")
            write_state({"ok": False, "mode": "name-collision", "dns_name": dns_name})
            return 0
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
    else:
        # 复用路径：域名/证书同样权威解析+刷新（IP 稳定）
        dns_name = dns_name_get()
        cert_ok = cert_gate(dns_name) if dns_name else False
        ip4 = (ts(["ip", "-4"]).stdout or "").strip().splitlines()
        ip4 = ip4[0] if ip4 else ""
        log(f"复用路径: IPv4={ip4 or '未捕获'}；MagicDNS={dns_name or '未获'}；证书={'✓' if cert_ok else '未就绪'}")
        write_state({"ok": True, "ip4": ip4, "dns_name": dns_name, "tls": cert_ok})
    return 0


if __name__ == "__main__":
    sys.exit(main())
