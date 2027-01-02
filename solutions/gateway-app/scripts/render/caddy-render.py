#!/usr/bin/env python3
"""caddy-render —— 种子渲染链单点：Caddyfile.tmpl+caddy_sites+名录+门状态 → Caddyfile+sites.caddy+discover.caddy。

容器内执行（net-discover 起始全量调用）。输入=env+模板+消费卷状态表+名录；输出=产物卷 caddy 子路径（原子替换）。
- 门地址源=消费卷 reports/network-status.json url 键（零 toml 解析零 gate_ip 键——解耦铁律）
- TS 证书=certs-ts 条件产物（在位→官方；缺失→降级门证书并如实标注）
- sites.caddy=NET 页面直出段（NET_PAGE=true 自动注入）+caddy_sites 路径条目（kind: proxy|static）
- discover.caddy=名录反代段（BEGIN/END 勿手改——事件期由 net-discover 刷新）
- host 站点条目=Caddyfile #BEGIN_HOST_SITES 段注入（独立站点块，三门同构 import）
"""
import json
import os
import re
import subprocess
import sys

TMPL = os.environ.get("CADDY_TMPL", "")  # 缺省=render_template(instance) 按形态选模板
TEMPLATES_DIR = os.environ.get("CADDY_TEMPLATES_DIR", "/opt/ai-infra/templates/caddy")
BIND_IF_TS = os.environ.get("BIND_IF_TS", "tailscale0")
BIND_IF_ET_DEFAULT = None  # instance 分支在使用处惰性取（INSTANCE 定义在后）


def interface_ip(name):
    """按接口名解析 IP（net 产物漂移自适应——零硬编码）。"""
    try:
        import socket
        import struct
        import fcntl
        sck = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            p = fcntl.ioctl(sck.fileno(), 0x8915, struct.pack("256s", name[:15].encode()))
            return socket.inet_ntoa(p[20:24])
        finally:
            sck.close()
    except Exception:
        return ""


def render_template(instance):
    """形态模板选择：shared=Caddyfile.tmpl / host=Caddyfile.host.tmpl（scripts/render/ 内——CADDY_TMPL 可覆写）。"""
    base = os.path.dirname(os.path.abspath(__file__))
    name = "Caddyfile.host.tmpl" if instance == "host" else "Caddyfile.tmpl"
    return os.environ.get("CADDY_TMPL", "") or os.path.join(base, name)


def cert_san_ips(path):
    """门证书 SAN IP 项（消费产物解析——EASYTIER_IP 双源之二；零 toml 解析）。"""
    try:
        out = subprocess.run(["openssl", "x509", "-in", path, "-noout", "-ext", "subjectAltName"],
                             capture_output=True, text=True).stdout
        return re.findall(r"IP Address:(\d+\.\d+\.\d+\.\d+)", out)
    except Exception:
        return []


def gate_sources(net_data, host_ips):
    """门地址源（皆卷内 net 产出）：TS=旁证 tailscale.json 优先（setup 幂等刷新产物——状态表
    prep 二手汇总可能含兄弟实例旧值）+状态表成功 url 回退；ET=状态表成功 url+证书 SAN IP 项
    排除 LAN 首址推导（cert-gen SAN=LAN 首址+ET 同源规则——零 toml 解析零网段硬编码）。"""
    status = read_json(f"{net_data}/reports/network-status.json") or []
    ts_row = next((r for r in status if r.get("gate") == "Tailscale"), {})
    et_row = next((r for r in status if r.get("gate") == "EasyTier"), {})
    ts_j = read_json(f"{net_data}/reports/tailscale.json")
    ts_host = ""
    if isinstance(ts_j, dict) and ts_j.get("ok") and ts_j.get("dns_name"):
        ts_host = str(ts_j["dns_name"]).strip()
    if not ts_host and ts_row.get("status") == "成功" and ts_row.get("url"):
        ts_host = str(ts_row["url"]).strip()
    et_ip = ""
    if et_row.get("status") == "成功" and et_row.get("url"):
        et_ip = str(et_row["url"]).strip()
    if not et_ip:
        et_j = read_json(f"{net_data}/reports/easytier.json")
        if isinstance(et_j, dict) and et_j.get("ok"):
            first_lan = host_ips[0] if host_ips else ""
            et_ip = next((ip for ip in cert_san_ips(f"{net_data}/certs/gateway-net.crt")
                          if ip != first_lan), "")
    return ts_host, et_ip


def read_json(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except Exception:
        return None


def atom(path, text):
    tmp = path + f".tmp.{os.getpid()}"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.replace(tmp, path)


def cert_pair(net_data, tls):
    """tls 口径：gate=门证书；ts=certs-ts 官方（缺失降级门证书）；其余=门证书。返回 (cert, key, note)。"""
    gate_c, gate_k = f"{net_data}/certs/gateway-net.crt", f"{net_data}/certs/gateway-net.key"
    ts_c, ts_k = f"{net_data}/certs-ts/ts.crt", f"{net_data}/certs-ts/ts.key"
    if tls == "ts" and os.path.isfile(ts_c) and os.path.getsize(ts_c) > 0:
        return ts_c, ts_k, "certs-ts 官方"
    return gate_c, gate_k, ("certs-ts 缺失——降级门证书" if tls == "ts" else "门证书")


def resolve_upstream(up, rows, host_ips):
    """上游三形态：host:port（宿主条目）| 容器名:port（名录解析）| 直连 host:port。"""
    up = str(up).strip()
    if up.startswith("host:"):
        port = up.split(":", 1)[1] or "80"
        return " ".join(f"{ip}:{port}" for ip in host_ips)
    name, _, port = up.partition(":")
    port = port or "80"
    ips = [r["ip"] for r in rows if r.get("name") == name and r.get("ip")]
    if ips:
        return " ".join(f"{ip}:{port}" for ip in ips)
    return up


def main():
    app_data = os.environ.get("APP_DATA_DIR", "/mnt/app-data")
    net_data = os.environ.get("NET_DATA_DIR", "/mnt/net-data")
    caddy_dir = f"{app_data}/caddy"
    lan_port = os.environ.get("LAN_PORT", "8000")
    instance = os.environ.get("NET_MODE", "shared")
    net_page = str(os.environ.get("NET_PAGE", "true")).lower() == "true"
    upstream_port = os.environ.get("DISCOVER_UPSTREAM_PORT", "80")
    host_ips = [ip for ip in os.environ.get("HOST_LAN_IPS", "").split() if ip]
    try:
        sites = json.loads(os.environ.get("CADDY_SITES", "[]") or "[]")
    except Exception:
        sites = []
    registry = read_json(f"{app_data}/discover/registry.json") or {"containers": []}
    rows = registry.get("containers") or []
    ts_host, et_ip = gate_sources(net_data, host_ips)

    tmpl_path = TMPL or render_template(instance)
    with open(tmpl_path, encoding="utf-8") as fh:
        text = fh.read()
    text = (text.replace("{{INSTANCE}}", instance)
                .replace("{{LAN_PORT}}", lan_port)
                .replace("{{CADDY_DIR}}", caddy_dir)
                .replace("{{TLS_CERT}}", f"{net_data}/certs/gateway-net.crt")
                .replace("{{TLS_KEY}}", f"{net_data}/certs/gateway-net.key")
                .replace("{{AUTO_HTTPS}}", "\tauto_https disable_redirects" if instance == "shared" else "\t# host 形态：显式 :80 站点已接管重定向（auto 缺省）"))

    # :80 站点条件块（跨域端口共存）：shared 形态=共享 gateway-net 栈——:80 让位 net-A report-serve
    # （net 域升级实锚：caddy FATAL bind :80 address already in use——A 摘除 :80 站点，http 访问 A 门=
    # 连接拒绝属预期口径，https 直达）；host 形态=宿主栈 :80 空闲——保留 301 redir。
    begin = text.find("#BEGIN_HTTP80_SITE")
    if begin >= 0:
        end = text.find("#END_HTTP80_SITE") + len("#END_HTTP80_SITE")
        if instance == "host":
            block = text[begin:end].replace("#BEGIN_HTTP80_SITE", "").replace("#END_HTTP80_SITE", "")
            text = text[:begin] + block + text[end:]
        else:
            text = (text[:begin]
                    + "# :80 站点未渲染——shared 共享栈形态下 :80 让位 net-A report-serve（跨域端口共存实锚）；"
                      "A 门=https 直达（443/:8000）\n"
                    + text[end:].replace("#END_HTTP80_SITE", "", 1))

    bind_if_et = os.environ.get("BIND_IF_ET") or ("easytier-shared" if instance == "shared" else "easytier-host")
    bind_if_ts = os.environ.get("BIND_IF_TS") or "tailscale0"
    ts_bind_ip = interface_ip(bind_if_ts)
    et_bind_ip = interface_ip(bind_if_et)
    text = (text.replace("{{TS_BIND_IP}}", ts_bind_ip or "{{TS_BIND_IP}}")
                .replace("{{ET_BIND_IP}}", et_bind_ip or "{{ET_BIND_IP}}"))
    # TS 门条件块（域名=状态表 MagicDNS 名；certs-ts 条件产物——缺失降级门证书）
    ts_cert, ts_key, ts_note = cert_pair(net_data, "ts")
    begin = text.index("#BEGIN_TS_SITE")
    end = text.index("#END_TS_SITE") + len("#END_TS_SITE")
    if ts_host:
        block = text[begin:end].replace("#BEGIN_TS_SITE", "").replace("#END_TS_SITE", "")
        block = (block.replace("{{TS_HOST}}", ts_host)
                      .replace("{{TS_TLS_CERT}}", ts_cert)
                      .replace("{{TS_TLS_KEY}}", ts_key))
        text = text[:begin] + block + text[end:]
    else:
        note = "certs-ts 官方证书在位但状态表 TS 门未就绪——make reload 刷新" if os.path.isfile(ts_cert) else "状态表 TS 门未就绪（A 实例 certs-ts 实态空=降级口径不渲染 TS 域名站点）"
        text = text[:begin] + f"# TS 门未渲染——{note}\n#END_TS_SITE_HANDLED" + text[end:].replace("#END_TS_SITE", "", 1)

    # ET 门条件块
    begin = text.find("#BEGIN_ET_SITE")
    end = text.find("#END_ET_SITE") + len("#END_ET_SITE")
    if et_ip:
        block = text[begin:end].replace("#BEGIN_ET_SITE", "").replace("#END_ET_SITE", "")
        text = text[:begin] + block.replace("{{ET_IP}}", et_ip) + text[end:]
    else:
        text = text[:begin] + "# ET 门未渲染——状态表 EasyTier 行未就绪（对端 tUN 绑定后 make reload 刷新）\n" + text[end:].replace("#END_ET_SITE", "", 1)

    # host 站点条目（独立站点块——块内路由+三门同构 import）
    host_sites = []
    for s in sites:
        host = str(s.get("host", "")).strip()
        if not host:
            continue
        inst_scope = str(s.get("instance", "all")).strip() or "all"
        if inst_scope != "all" and inst_scope != instance:
            continue  # 实例隔离口径
        name = str(s.get("name", "")).strip() or "site"
        kind = str(s.get("kind", "proxy")).strip() or "proxy"
        path = str(s.get("path", "")).strip() or f"/{name}/*"
        c, k, _ = cert_pair(net_data, str(s.get("tls", "gate")))
        body = f"\ttls {c} {k}\n"
        if kind == "static":
            root = str(s.get("root", "")).strip() or f"{app_data}/sites/{name}"
            body += f"\thandle_path {path} {{\n\t\troot * {root}\n\t\tfile_server\n\t}}\n"
        else:
            up = resolve_upstream(s.get("upstream", ""), rows, host_ips)
            body += f"\thandle_path {path} {{\n\t\treverse_proxy {up}\n\t}}\n"
        body += f"\timport {caddy_dir}/sites.caddy\n\timport {caddy_dir}/discover.caddy\n"
        host_sites.append(f"https://{host}:443 {{\n{body}}}\n")
    begin = text.find("#BEGIN_HOST_SITES")
    end = text.find("#END_HOST_SITES") + len("#END_HOST_SITES")
    if host_sites:
        text = text.rstrip("\n") + "\n" + "".join(host_sites) + "\n"

    # sites.caddy：NET 页面直出段（自动注入）+路径条目（proxy/static）
    seg = ["# BEGIN caddy_sites（渲染产物——勿手改）"]
    if net_page:
        seg += [
            "@net_no_slash path /net",
            "redir @net_no_slash /net/ 301",
            "handle_path /net/* {",
            f"\troot * {app_data}/net-page",
            "\tfile_server",
            "}",
        ]
    n_path = 0
    for s in sites:
        name = str(s.get("name", "")).strip()
        if not name:
            continue
        inst_scope = str(s.get("instance", "all")).strip() or "all"
        if inst_scope != "all" and inst_scope != instance:
            continue  # 实例隔离——非本实例条目不渲染路由（A/B 门不混用拍板口径）
        if str(s.get("host", "")).strip():
            continue  # host 站点条目走 HOST_SITES 段
        kind = str(s.get("kind", "proxy")).strip() or "proxy"
        path = str(s.get("path", "")).strip() or f"/{name}"
        path = path.rstrip("/") or f"/{name}"
        path_match = f"{path}/*"
        path_base = path
        tmpl_name = str(s.get("template", "")).strip()
        desc = str(s.get("description", "")).strip()
        seg.append(f"# site: {name}（kind={kind} instance={inst_scope}）")
        if kind == "static":
            root = str(s.get("root", "")).strip() or f"{app_data}/sites/{name}"
            seg += [f"handle_path {path_match} {{", f"\troot * {root}", "\tfile_server", "}"]
        else:
            up = resolve_upstream(s.get("upstream", ""), rows, host_ips)
            if tmpl_name:
                try:
                    with open(os.path.join(TEMPLATES_DIR, f"{tmpl_name}.tmpl"), encoding="utf-8") as fh:
                        body = fh.read()
                    body = (body.replace("{{NAME}}", name).replace("{{PATH}}", path_match)
                                .replace("{{PATH_BASE}}", path_base)
                                .replace("{{UPSTREAM}}", up).replace("{{DESCRIPTION}}", desc))
                    seg.append(body)
                except Exception as exc:
                    seg.append(f"# site: {name} 模板缺失回退 generic（{tmpl_name}: {str(exc)[:60]}）")
                    seg += [f"handle_path {path_match} {{", f"\treverse_proxy {up}", "}"]
            else:
                seg += [f"handle_path {path_match} {{", f"\treverse_proxy {up}", "}"]
        n_path += 1
    if net_page:
        seg.append("# NET 页面直出（net_discover.net_page=true 自动注入——discover 渲染刷新）")
    if str(os.environ.get("HEALTH_REPORT", "true")).lower() == "true":
        seg += [
            "@report_no_slash path /report",
            "redir @report_no_slash /report/ 301",
            "handle_path /report/* {",
            f"\troot * {app_data}/report",
            "\tfile_server",
            "}",
            "# 测试报告直出（health_report=true 自动注入——health-probe 60s 渲染刷新）",
        ]
    seg.append("# END caddy_sites")
    atom(f"{caddy_dir}/sites.caddy", "\n".join(seg) + "\n")

    # discover.caddy：名录反代段（事件期由 net-discover 刷新）——上游端口=名录首个 internal TCP 端口（零猜测）
    seg = ["# BEGIN ai-infra-discover（发现器渲染——勿手改）",
           "# 动态轨上游端口=名录该容器首个 internal TCP 端口（Ports 字段）；无端口回落 DISCOVER_UPSTREAM_PORT",
           "# published 候选（宿主级反代——经 HOST_LAN_IPS:published 可达）:"]
    for r in rows:
        name, ip, ports = r.get("name", ""), r.get("ip", ""), r.get("ports") or []
        if not name or not ip:
            continue
        internal = next((str(p.get("PrivatePort")) for p in ports
                         if p.get("Type") == "tcp" and p.get("PrivatePort")), upstream_port)
        seg += [f"handle_path /{name}/* {{", f"\treverse_proxy {ip}:{internal}", "}"]
        for p in ports:
            if p.get("PublicPort"):
                seg.append(f"#   {name}: {p.get('PrivatePort')}→{p.get('IP', '0.0.0.0')}:{p['PublicPort']}/{p.get('Type')}")
    seg.append("# END ai-infra-discover")
    atom(f"{caddy_dir}/discover.caddy", "\n".join(seg) + "\n")

    atom(f"{caddy_dir}/Caddyfile", text)
    print(f"[caddy-render] 种子渲染完成（实例={instance} TS={'%s' % (ts_host or '未就绪')} ET={et_ip or '未就绪'} "
          f"路径条目={n_path} 名录行={len(rows)} NET页={'on' if net_page else 'off'} TS证书={ts_note}）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
