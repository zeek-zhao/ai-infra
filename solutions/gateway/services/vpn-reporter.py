#!/usr/bin/env python3
"""vpn-reporter —— VPN 管理页生成器（selfcheck-reporter 同型；零端口）

周期采集 vpn 组件状态（tailscale/easytier/cloudflared/vpn 形态运行态）→
index.html + 二维码 SVG 写 output/reports/vpn/（容器内挂载目录），caddy
services/vpn 片段 file_server 直出 /vpn/ 管理页——无监听端口。

双形态二维码（需求方拍板：b 认证优先，a 按需）：
  形态 b 扫码认证：tailscale/cloudflared 登录认证 URL → QR SVG（短时效安全）
    URL 来源优先级：TAILSCALE_LOGIN_URL/CLOUDFLARED_LOGIN_URL env（部署/测试
    注入）> 组件真实输出（tailscale status --json NeedsLogin→up 输出）> 未生成
  形态 a 扫码连接：vpn=exit-node/upstream 启用时 wireguard conf/easytier
    name+token → QR SVG（凭据本体——仅启用态生成，页面 LAN+state 权限面）
    内容来源：VPN_WG_CONF/VPN_EASYTIER_JOIN env（部署注入）> 未生成

二维码库选型：Python qrcode（pip 层，纯 python SVG 输出免 pillow）优先于
qrencode（apt 二进制）——库缺失=页面标注未生成（不致命）。
vpn 关闭（GATEWAY_VPN=none 且无组网件开关）→ 退出 0（零呈现/零进程；
supervisor autorestart=unexpected 对正常退出不重启）。
"""
import html
import json
import os
import subprocess
import sys
import time

REPORT_DIR = os.environ.get("VPN_DIR", "/opt/ai-infra/reports/vpn")
INTERVAL = int(os.environ.get("VPN_INTERVAL", "60"))

COMPONENTS = [
    ("tailscale", ["tailscale", "version"], "GATEWAY_TAILSCALE", "true"),
    ("easytier-core", ["easytier-core", "--version"], "GATEWAY_EASYTIER", "true"),
    ("cloudflared", ["cloudflared", "--version"], "GATEWAY_CLOUDFLARED", "true"),
]


def log(msg):
    print("vpn-reporter: %s" % msg, flush=True)


def run(cmd, timeout=15):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.returncode, (r.stdout or ""), (r.stderr or "")
    except FileNotFoundError:
        return None, "", "二进制不可得（未安装）"
    except Exception as exc:
        return 1, "", str(exc)


def enabled_map():
    return {name: os.environ.get(env, "").strip().lower() == val
            for name, _cmd, env, val in COMPONENTS}


def any_enabled(enabled, vpn_mode):
    return vpn_mode not in ("", "none") or any(enabled.values())


def collect_status(enabled, vpn_mode):
    """组件开关/运行态采集（真实命令输出；认证 URL 提取）。"""
    rows = [{"item": "vpn 形态", "enabled": vpn_mode not in ("", "none"),
             "detail": vpn_mode or "none（关）"}]
    login_urls = {}
    for name, cmd, _env, _val in COMPONENTS:
        row = {"item": name, "enabled": enabled[name]}
        rc, out, err = run(cmd)
        row["installed"] = rc is not None
        row["version"] = (out or err).strip().splitlines()[0] if (out or err).strip() else ""
        if name == "tailscale" and enabled[name]:
            rc_ts, _out_ts, body = run(["tailscale", "status", "--json"])
            if body and '"NeedsLogin"' in body:
                rc2, out2, err2 = run(["tailscale", "up"], timeout=10)
                blob = out2 + err2
            elif body:
                blob = body
            else:
                blob = ""
            for token_line in blob.splitlines():
                if "https://login.tailscale.com" in token_line:
                    login_urls["tailscale"] = token_line.strip().split()[-1]
                    break
        row["running"] = rc == 0
        rows.append(row)
    if enabled.get("cloudflared"):
        env_url = os.environ.get("CLOUDFLARED_LOGIN_URL", "").strip()
        if env_url:
            login_urls["cloudflared"] = env_url
    if os.environ.get("TAILSCALE_LOGIN_URL", "").strip():
        login_urls["tailscale"] = os.environ["TAILSCALE_LOGIN_URL"].strip()
    return rows, login_urls


def qr_svg(data, path):
    """二维码 SVG 生成（Python qrcode 库；缺库返回 False——页面标注未生成）。"""
    try:
        import qrcode
        import qrcode.image.svg
    except ImportError:
        return False
    img = qrcode.make(data, image_factory=qrcode.image.svg.SvgPathImage)
    img.save(path)
    return True


def four_gates():
    """四门地址清单（v4.1 恒显四行：未启用组件=标注行；启用=可达地址）。"""
    lan_ip = os.environ.get("LAN_ADDR", "127.0.0.1")
    lan_port = os.environ.get("LAN_PORT", "8000")
    gates = {"局域网（默认门）": f"http://{lan_ip}:{lan_port}/"}
    def _ts():
        # v4 TS 短名接入：MagicDNS 域名形态优先（https://gateway.<tailnet>.ts.net/
        # 官方证书直连零警告）；无域名（tailnet HTTPS 未开）回退 ip4:443
        try:
            with open(os.path.join(REPORT_DIR, "tailscale.json"), encoding="utf-8") as fh:
                t = json.load(fh)
            if t.get("dns_name"):
                return f"https://{t['dns_name']}/"
            if t.get("ok") and t.get("ip4"):
                return f"http://{t['ip4']}:443/"
        except Exception:
            pass
        return ""
    def _et():
        try:
            with open(os.path.join(REPORT_DIR, "easytier.json"), encoding="utf-8") as fh:
                e = json.load(fh)
            if e.get("ok") and e.get("ip4"):
                return f"http://{e['ip4']}:443/"
        except Exception:
            pass
        return ""
    def _cf():
        cfh = os.environ.get("CF_HOSTNAME", "").strip()
        try:
            with open(os.path.join(REPORT_DIR, "cloudflared.json"), encoding="utf-8") as fh:
                c = json.load(fh)
            if c.get("ok") and c.get("public"):
                return c["public"] + "/"
        except Exception:
            pass
        return (f"https://{cfh}/" if cfh else "")
    ts_enabled = os.environ.get("GATEWAY_TAILSCALE", "").strip().lower() == "true"
    et_enabled = os.environ.get("GATEWAY_EASYTIER", "").strip().lower() == "true"
    cf_enabled = bool(os.environ.get("CF_EMAIL", "").strip()) and \
        bool((os.environ.get("CF_API_TOKEN", "") or os.environ.get("CF_KEY", "")).strip())
    gates["Tailscale"] = _ts() or ("未启用——gateway.yaml components.tailscale 启用" if not ts_enabled else "注册中…")
    et_state = ""
    try:
        with open(os.path.join(REPORT_DIR, "easytier.json"), encoding="utf-8") as fh:
            et_state = json.load(fh).get("mode", "")
    except Exception:
        pass
    gates["EasyTier"] = _et() or ("未启用——gateway.yaml components.easytier 启用" if not et_enabled
                                  else ("运行中·等待 EasyTier 网络（toml 对端）" if "dhcp-auto" in et_state
                                        else "等待静态 IP 核验（dhcp=true 自动分配亦可）"))
    cfh = os.environ.get("CF_HOSTNAME", "").strip()
    gates["cloudflared"] = _cf() or (f"配置中…（{cfh}）" if cf_enabled and cfh else
                                     ("未指定域名" if cf_enabled else "未启用——gateway.yaml components.cloudflared 启用"))
    return gates


def render_index(rows, qrs, gates):
    ts = time.strftime("%Y-%m-%d %H:%M:%S %z")
    rows_html = []
    for r in rows:
        st = "启用" if r.get("enabled") else "关闭"
        run = {True: "运行中", False: "未运行", None: "未安装"}[r.get("running")]
        rows_html.append(f"<tr><td>{html.escape(str(r['item']))}</td>"
                         f"<td>{html.escape(st)}</td><td>{html.escape(run)}</td>"
                         f"<td>{html.escape(str(r.get('version', r.get('detail', ''))))[:80]}</td></tr>")
    qr_html = []
    for name, (path, data, ok) in sorted(qrs.items()):
        # URL 文本恒显（QR 缺库时仍可复制/手动访问——管理页信息完整性）
        body = (f"<img src='{html.escape(os.path.basename(path))}' width='200' height='200'/>"
                if ok else "<p class='d'>QR 未生成（qrcode 库缺失——镜像 pip 层待 CI）</p>")
        qr_html.append(f"<div class='qr'><h3>{html.escape(name)}</h3>{body}"
                       f"<p class='d'>{html.escape(data[:120])}{'…' if len(data) > 120 else ''}</p></div>")
    return f"""<!doctype html><html lang="zh"><head><meta charset="utf-8">
<title>gateway VPN 管理</title>
<style>body{{font-family:system-ui;margin:2rem}}table{{border-collapse:collapse;margin-bottom:1.5rem}}
td,th{{border:1px solid #ccc;padding:.5rem;text-align:left}}th{{background:#f5f5f5}}
.qr{{display:inline-block;margin:1rem;vertical-align:top}}.d{{max-width:200px;font-size:.8rem;color:#555}}</style></head><body>
<h1>gateway VPN / 多门管理 <span id="gate-badge" style="background:#1e88e5;color:#fff;border-radius:6px;padding:2px 10px;font-size:.75em;vertical-align:middle">局域网</span></h1><p>生成时间: {ts}（周期刷新；本页只读——开关经 gateway.yaml components.* 修改后 make up 重部署）</p>
<script>
(function () {{
  var qs = new URLSearchParams(location.search).get("gate");
  var known = ["LAN", "Tailscale", "EasyTier", "cloudflared"];
  var gate = known.indexOf(qs) >= 0 ? qs : (localStorage.getItem("gw-gate") || "LAN");
  if (qs && known.indexOf(qs) >= 0) localStorage.setItem("gw-gate", qs);
  var names = {{LAN: "局域网", Tailscale: "Tailscale", EasyTier: "EasyTier", cloudflared: "cloudflared"}};
  document.getElementById("gate-badge").textContent = "门: " + (names[gate] || gate);
}})();
</script>
<h2>四门地址清单</h2><table>{''.join(f'<tr><td>{html.escape(k)}</td><td><a href="{html.escape(v)}">{html.escape(v)}</a></td></tr>' for k, v in gates.items())}</table>
<p>三标签（本页相对链接，四门通用）：<a href="/">Home 门户</a> · <a href="/selfcheck/">质检中心</a> · <a href="/vpn/">VPN 管理</a></p>
<h2>组件开关/状态</h2>
<table><tr><th>组件/形态</th><th>开关</th><th>运行态</th><th>版本/说明</th></tr>{''.join(rows_html)}</table>
<h2>扫码认证（形态 b）</h2>{''.join(qr_html) if qrs else '<p>暂无可展示二维码</p>'}
<h2>操作指引</h2>
<ol><li>修改 gateway.yaml components.*（tailscale/easytier/cloudflared/vpn）</li>
<li>make up 重部署生效</li><li>启用后本页自动呈现认证/连接二维码（短时效，勿外传）</li></ol>
</body></html>"""


def main():
    enabled = enabled_map()
    vpn_mode = os.environ.get("GATEWAY_VPN", "none").strip()
    if not any_enabled(enabled, vpn_mode):
        log("vpn 组件全关——零呈现（正常退出）")
        return 0
    has_qr = True
    try:
        import qrcode  # noqa: F401
    except ImportError:
        has_qr = False
        log("qrcode 库缺失——二维码暂不生成（镜像 pip 层待 CI；页面标注）")
    log(f"start（零端口周期报告 interval={INTERVAL}s → {REPORT_DIR}）")
    while True:
        try:
            rows, login_urls = collect_status(enabled, vpn_mode)
            os.makedirs(REPORT_DIR, exist_ok=True)
            qrs = {}
            # 形态 b：认证二维码（优先）
            for comp, url in sorted(login_urls.items()):
                p = os.path.join(REPORT_DIR, f"qr-{comp}-login.svg")
                qrs[f"{comp} 登录认证（形态 b）"] = (p, url, qr_svg(url, p) if has_qr else False)
            # 形态 a：连接二维码（按需——vpn 形态启用）
            if vpn_mode not in ("", "none"):
                wg = os.environ.get("VPN_WG_CONF", "").strip()
                if wg:
                    p = os.path.join(REPORT_DIR, "qr-wireguard-conf.svg")
                    qrs["WireGuard 连接配置（形态 a）"] = (
                        p, wg[:80], qr_svg(wg, p) if has_qr else False)
                et = os.environ.get("VPN_EASYTIER_JOIN", "").strip()
                if et:
                    p = os.path.join(REPORT_DIR, "qr-easytier-join.svg")
                    qrs["EasyTier 加入配置（形态 a）"] = (
                        p, et[:80], qr_svg(et, p) if has_qr else False)
                if not wg and not et and has_qr:
                    qrs["WireGuard 连接配置（形态 a）"] = (
                        "", "启用后经 VPN_WG_CONF 注入配置生成", False)
            gates = four_gates()
            with open(os.path.join(REPORT_DIR, "index.html"), "w", encoding="utf-8") as fh:
                fh.write(render_index(rows, qrs, gates))
            with open(os.path.join(REPORT_DIR, "addresses.json"), "w", encoding="utf-8") as fh:
                json.dump(gates, fh, ensure_ascii=False, indent=2)
            with open(os.path.join(REPORT_DIR, "status.json"), "w", encoding="utf-8") as fh:
                json.dump({"rows": rows, "login_urls": login_urls,
                           "vpn_mode": vpn_mode}, fh, ensure_ascii=False, indent=2)
            log(f"报告落盘 {REPORT_DIR}（组件 {len(rows)} 项，QR {len(qrs)} 组）")
        except Exception as exc:
            import traceback
            log(f"报告异常（降级续跑）: {exc}")
            traceback.print_exc()
        time.sleep(INTERVAL)


if __name__ == "__main__":
    import json  # noqa: F401  —— status.json 使用
    sys.exit(main())
