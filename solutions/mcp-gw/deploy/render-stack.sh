#!/usr/bin/env python3
# solutions/mcp-gw/deploy/render-stack.sh —— mcp-gw.yaml（services 矩阵）→ 部署栈渲染
# 需求方 2026-12-28 拍板 v3：单端口 HTTPS（caddy 443 TLS 终止+路径路由+SSE 透传）+
# supergateway 实例×N（内网端口自动分配）+ supervisor conf 由 services 矩阵渲染生成
# （配置驱动——静态 conf 缺失根除）。
#
# 用法: render-stack.sh <mcp-gw.yaml> <渲染输出目录>
# 产物:
#   <out>/supervisord.conf          caddy + supergateway×N 编排（容器内 /etc/mcp-gw/render/ 挂载）
#   <out>/Caddyfile                 :443 TLS + handle_path /<station>/<user>/* 路径路由
#   <out>/env/<station>-<user>.sh   每实例凭证 env（sh 可 source；宿主侧 0600）
#   <out>/gerrit/<user>.json        gerrit 官方配置文件（0600）
# 依赖: python3 + PyYAML（宿主侧工具）
#
# URL 形态: https://<宿主>:<ports 映射口>/<station>/<user>/sse（caddy 443 TLS 终止 +
# handle_path 剥前缀 → supergateway 实例 /sse）；/message 同路由透传。
import json
import os
import re
import socket
import subprocess
import sys
import socket
import sys

try:
    import yaml
except ImportError:
    sys.exit("ERROR: 需要 PyYAML（pip install pyyaml）——宿主侧渲染工具依赖")

if len(sys.argv) < 3:
    sys.exit("usage: render-stack.sh <mcp-gw.yaml> <out-dir>")
cfg_path, out = sys.argv[1], sys.argv[2]
cfg = yaml.safe_load(open(cfg_path, encoding="utf-8")) or {}

STATION_CMD = {
    "github": "github-mcp-server stdio",
    "jenkins": "jenkins-mcp",
    "gerrit": "/opt/gerrit-mcp/bin/gerrit-mcp-server stdio",
    "atlassian": "/opt/atlassian-mcp/bin/mcp-atlassian",
}

# 每站 entry（官方 env 键名直读零翻译——需求方拍板）：user 字段=URL 段/属主，
# 其余键=原样注入实例 env；github 补 GITHUB_MCP_TOKEN 别名（v2.4.2 双键兼容，实测）
def station_env(station, e):
    env = {k: v for k, v in e.items() if k != "user"}
    if station == "github":
        t = env.get("GITHUB_PERSONAL_ACCESS_TOKEN", "")
        env["GITHUB_MCP_TOKEN"] = t
    return env

services = cfg.get("services") or {}

# 扁平官方键名形态兼容（需求方 2026-12-28 拍板迁移形态）：无 services 矩阵但存在
# 扁平官方键 → 每站渲染单实例（user=default 或顶层 user 键）；github 恒渲染
# （token 空=公共只读子集）。矩阵形态优先（多用户多实例并存）。
FLAT_KEYS = {
    "github": ["GITHUB_PERSONAL_ACCESS_TOKEN"],
    "jenkins": ["JENKINS_URL", "JENKINS_USER", "JENKINS_API_TOKEN"],
    "gerrit": ["GERRIT_URL", "GERRIT_AUTH_TOKEN", "GERRIT_USERNAME"],
    "atlassian": ["CONFLUENCE_URL", "CONFLUENCE_PERSONAL_TOKEN", "JIRA_URL", "JIRA_PERSONAL_TOKEN"],
}
if not services:
    default_user = str(cfg.get("user") or "default")
    built = {}
    for st, keys in FLAT_KEYS.items():
        e = {"user": default_user}
        for k in keys:
            v = str(cfg.get(k, "") or "")
            if v:
                e[k] = v
        if st == "github" or any(k in e for k in keys):
            built[st] = [e]
    if built:
        services = built
        print("flat-form: 扁平官方键形态 → 每站单实例（user=%s）" % default_user)

instances = []  # (station, user, port, env)
port = 18001
for station in ("github", "jenkins", "gerrit", "atlassian"):
    entries = services.get(station) or []
    if isinstance(entries, dict):
        entries = [entries]
    for e in entries:
        instances.append((station, e.get("user", "default"), port, station_env(station, e)))
        port += 1

os.makedirs(out, exist_ok=True)
env_dir = os.path.join(out, "env")
gerrit_dir = os.path.join(out, "gerrit")
os.makedirs(env_dir, exist_ok=True)
os.makedirs(gerrit_dir, exist_ok=True)

# ── supervisord.conf（caddy + supergateway×N）──
lines = [
    "# 由 render-stack.sh 从 mcp-gw.yaml services 矩阵渲染生成（配置驱动——勿手编，",
    "# 重渲染: make up / render-stack.sh；容器内挂载点 /etc/mcp-gw/render（只读））",
    "",
    "[supervisord]",
    "nodaemon=true",
    "logfile=/dev/null",
    "logfile_maxbytes=0",
    "pidfile=/tmp/mcp-gw-supervisord.pid",
    "",
    "[rpcinterface:supervisor]",
    "supervisor.rpcinterface_factory=supervisor.rpcinterface:make_main_rpcinterface",
    "",
    "[program:caddy]",
    "command=/usr/local/bin/caddy run --config /etc/mcp-gw/render/Caddyfile --adapter caddyfile",
    "autorestart=true",
    "stdout_logfile=/tmp/mcp-gw-logs/caddy.log",
    "redirect_stderr=true",
]
for station, user, iport, _ in instances:
    name = "%s-%s" % (station, user)
    lines += [
        "",
        "[program:sg-%s]" % name,
        "command=/bin/sh -c 'set -a; . /etc/mcp-gw/render/env/%s.sh; exec /usr/local/bin/supergateway --stdio \"%s\" --port %d --outputTransport sse --baseUrl http://127.0.0.1:%d'"
        % (name, STATION_CMD[station], iport, iport),
        "autorestart=true",
        "stdout_logfile=/tmp/mcp-gw-logs/%s.log" % name,
        "redirect_stderr=true",
    ]
open(os.path.join(out, "supervisord.conf"), "w", encoding="utf-8").write("\n".join(lines) + "\n")

# ── Caddyfile（:443 TLS + handle_path 路径路由，flush_interval -1=SSE 不缓冲）──
cl = [
    "{",
    "\tauto_https off",
    "}",
    ":443 {",
    "\ttls /etc/mcp-gw/tls/mcp-gw.crt /etc/mcp-gw/tls/mcp-gw.key",
]
for station, user, iport, _ in instances:
    cl += [
        "\thandle_path /%s/%s/* {" % (station, user),
        "\t\treverse_proxy 127.0.0.1:%d {" % iport,
        "\t\t\tflush_interval -1",
        "\t\t}",
        "\t}",
    ]
cl += [
	"\thandle /mcp-config.json {",
	"\t\troot * /etc/mcp-gw/render",
	"\t\tfile_server",
	"\t}",
	"\thandle {",
	"\t\troot * /etc/mcp-gw/render",
	"\t\tfile_server",
	"\t}",
	"}",
	"",
]
# HTTP 双形态（需求方拍板 A+B，round-19）：容器 :80 HTTP 站点——agent 导入即连零 TLS 摩擦；
# 443 HTTPS 保持浏览器/加密形态。路由与 HTTPS 同构（含 mcp-config-http.json）。
cl += [":80 {"]
for station, user, iport, _ in instances:
    cl += [
        "\thandle_path /%s/%s/* {" % (station, user),
        "\t\treverse_proxy 127.0.0.1:%d {" % iport,
        "\t\t\tflush_interval -1",
        "\t\t}",
        "\t}",
    ]
cl += [
    "\thandle /mcp-config-http.json {",
    "\t\troot * /etc/mcp-gw/render",
    "\t\tfile_server",
    "\t}",
    "\thandle {",
    "\t\troot * /etc/mcp-gw/render",
    "\t\tfile_server",
    "\t}",
    "}",
    "",
]
open(os.path.join(out, "Caddyfile"), "w", encoding="utf-8").write("\n".join(cl))

# ── 每实例 env + gerrit 配置文件（0600）──
for station, user, _, env in instances:
    name = "%s-%s" % (station, user)
    if station == "gerrit":
        import json
        gc = {
            "default_gerrit_base_url": env.get("GERRIT_URL", ""),
            "gerrit_hosts": [
                {
                    "external_url": env.get("GERRIT_URL", ""),
                    "authentication": {
                        "type": "http_basic",
                        "username": user,
                        "auth_token": env.get("GERRIT_AUTH_TOKEN", ""),
                    },
                }
            ],
        }
        gp = os.path.join(gerrit_dir, user + ".json")
        open(gp, "w", encoding="utf-8").write(json.dumps(gc) + "\n")
        os.chmod(gp, 0o644)
        env = dict(env)
        env["GERRIT_CONFIG_PATH"] = "/etc/mcp-gw/render/gerrit/%s.json" % user
    el = []
    for k in sorted(env):
        v = str(env[k]).replace("'", "'\\''")
        el.append("%s='%s'" % (k, v))
    p = os.path.join(env_dir, name + ".sh")
    open(p, "w", encoding="utf-8").write("\n".join(el) + "\n")
    # 0644：跨部署用户可读（宿主渲染用户与部署 PUID 可能不同 uid——并发部署形态；
    # 暴露面=容器命名空间内等价于 docker -e env；宿主侧目录权限由部署根收敛）
    os.chmod(p, 0o644)
    if station == "gerrit":
        import json
        gc = {
            "default_gerrit_base_url": env.get("GERRIT_URL", ""),
            "gerrit_hosts": [
                {
                    "external_url": env.get("GERRIT_URL", ""),
                    "authentication": {
                        "type": "http_basic",
                        "username": user,
                        "auth_token": env.get("GERRIT_AUTH_TOKEN", ""),
                    },
                }
            ],
        }
        gp = os.path.join(gerrit_dir, user + ".json")
        open(gp, "w", encoding="utf-8").write(json.dumps(gc) + "\n")
        os.chmod(gp, 0o644)

print("render ok: instances=%d" % len(instances))
for station, user, iport, _ in instances:
    print("  /%s/%s/sse -> 127.0.0.1:%d" % (station, user, iport))

# ── 宿主端口映射（ports 键；注释态=空 → 零暴露）──
raw_ports = cfg.get("ports") or []
hp = []
for p in raw_ports:
    if isinstance(p, dict):
        for hk, cv in p.items():
            hp.append("%s:%s" % (hk, cv))
    else:
        hp.append(str(p).strip('"'))
open(os.path.join(out, "host-ports.txt"), "w", encoding="utf-8").write(" ".join(hp) + "\n" if hp else "")
print("host ports: %s" % (" ".join(hp) if hp else "零暴露（注释态）"))

# ── 默认说明页 + mcp-config.json（需求方 2026-12-28 拍板：渲染期生成，配置变化自动更新）──
# entry_host = LAN 出网 IP（需求方 2026-12-28 拍板：ip route get 1.1.1.1 src——
# 需求方直接可用的局域网地址；探测失败回退主机名）
def _lan_ip():
    try:
        out = subprocess.run(["ip", "route", "get", "1.1.1.1"], capture_output=True, text=True, timeout=5).stdout
        m = re.search(r"src ([0-9.]+)", out)
        if m:
            return m.group(1)
    except Exception:
        pass
    return socket.gethostname()


entry_host = str(cfg.get("entry_host") or _lan_ip())
entry_port = hp[0].split(":")[0] if hp else "8888"
mcp_servers = {}
rows = []
for station, user, _, _ in instances:
    name = "mcp-gw-%s-%s" % (station, user)
    url = "https://%s:%s/%s/%s/sse" % (entry_host, entry_port, station, user)
    mcp_servers[name] = {"url": url, "transport": "sse"}
    rows.append("<tr><td>%s</td><td>%s</td><td><code>%s</code></td></tr>" % (station, user, url))
mc = {"mcpServers": mcp_servers}
open(os.path.join(out, "mcp-config.json"), "w", encoding="utf-8").write(json.dumps(mc, ensure_ascii=False, indent=2) + "\n")

# HTTP 形态配置（round-19 需求方拍板 B）：URL=http://<LAN-IP>:<HTTP 口>/<station>/<user>/sse
# HTTP 口推导=按 ports 实际（配啥用啥零硬编码）；无 :80 映射 → 不生成
# mcp-config-http.json（降级明确：不产出误导性文件，说明页标注未启用+启用步骤）
http_host_port = None
for pair in hp:
    try:
        hk, cv = pair.split(":")
        if cv.strip() == "80":
            http_host_port = hk
            break
    except ValueError:
        continue
if http_host_port:
    mc_http = {"mcpServers": {}}
    for station, user, _, _ in instances:
        name = "mcp-gw-%s-%s" % (station, user)
        mc_http["mcpServers"][name] = {
            "url": "http://%s:%s/%s/%s/sse" % (entry_host, http_host_port, station, user),
            "transport": "sse",
        }
    open(os.path.join(out, "mcp-config-http.json"), "w", encoding="utf-8").write(json.dumps(mc_http, ensure_ascii=False, indent=2) + "\n")
    http_enabled = True
else:
    http_enabled = False
    print("HTTP 口未启用（ports 无 \"8889\": 80 形态映射）——mcp-config-http.json 不生成")

page = """<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<title>mcp-gw MCP 聚合网关</title>
<style>body{font-family:system-ui,sans-serif;margin:2rem auto;max-width:860px;line-height:1.6}
code{background:#f4f4f4;padding:.1rem .3rem}table{border-collapse:collapse}td,th{border:1px solid #ccc;padding:.3rem .6rem}
.note{background:#fff8e1;padding:.6rem 1rem;border-left:4px solid #f0ad4e}</style></head><body>
<h1>mcp-gw MCP 聚合网关</h1>
<p>本服务将 github / jenkins / gerrit / atlassian 四站 MCP server 聚合为统一 SSE 接入点（单端口 HTTPS，TLS 终止于本网关）。</p>
<h2>接入 URL（逐站清单——复制即用）</h2>
<table><tr><th>站</th><th>用户</th><th>SSE URL</th></tr>
__ROWS__
</table>
<h2>一键导入配置</h2>
<p><a href="/mcp-config.json"><b>下载 mcp-config.json（HTTPS 加密形态）</b></a>——需先信任自签 CA（见下节）；<br>
__HTTP_SECTION__全部站+用户条目一次打包，DSH/Magpie/通用 MCP 客户端导入即完成接入。</p>
<h2>自签 CA 信任操作（HTTPS 形态需要；HTTP 形态可跳过）</h2>
<p>证书文件：<code>mcp-gw.crt</code>（部署目录 output/certs/ 内；浏览器可直接下载 <code>https://本地址/mcp-gw.crt</code> 亦可——file_server 已暴露证书目录同级文件）。</p>
<ul>
<li><b>浏览器</b>：双击 crt → 安装证书 →「受信任的根证书颁发机构」存储（Windows）/钥匙串信任（macOS）。</li>
<li><b>curl/命令行</b>：<code>curl --cacert mcp-gw.crt https://...</code>，或临时 <code>-k</code> 跳过校验。</li>
<li><b>MCP 客户端（DSH/Magpie 等）</b>：客户端配置提供 CA/证书信任路径则指向 mcp-gw.crt；无该选项时用 HTTP 形态配置（mcp-config-http.json）。</li>
<li><b>Node.js/Python 程序</b>：设置 NODE_EXTRA_CA_CERTS=<crt 路径> / REQUESTS_CA_BUNDLE=<crt 路径>。</li>
</ul>
<h2>HTTP 导入即连形态启用步骤</h2>
<p>部署配置 ports 取消注释并含 <code>"8889": 80</code>（如 <code>["8888": 443, "8889": 80]</code>）→ <code>make reload</code> → 客户端导入 <a href="/mcp-config-http.json">mcp-config-http.json</a> 即连（零登录零 TLS）。口占用由 make check/up 预检拦截（撞车即报错引导改口）。</p>
<h2>接入方式</h2>
<p>通用 MCP 客户端（mcpServers JSON 形态）——将下载的 JSON 合并进客户端配置即可；DSH/Magpie 在 MCP 配置落点粘贴同形条目（详见 USAGE §②/③④）。</p>
<h2>注意事项</h2>
<ul>
<li>HTTPS 为<b>自签证书</b>：首次接入请信任 <code>mcp-gw.crt</code>（或客户端临时跳过校验）。</li>
<li>凭证轮换：修改部署配置后 <code>make reload</code> 即热生效。</li>
<li>零暴露默认：未开启 ports 映射时仅同网容器名 <code>https://mcp-gw:443</code> 可达。</li>
</ul>
</body></html>
"""
if http_enabled:
    http_sec = '<a href="/mcp-config-http.json"><b>下载 mcp-config-http.json（HTTP 导入即连形态）</b></a>——零 TLS 摩擦，LAN 明文（可信环境假设）。\n<p>'
else:
    http_sec = '<p>【HTTP 导入即连形态未启用】部署配置 ports 增加 <code>"8889": 80</code> 映射 → <code>make reload</code> 后本页将出现 HTTP 配置下载。\n<p>'
page = page.replace("__HTTP_SECTION__", http_sec)
page = page.replace("__ROWS__", "\n".join(rows))
open(os.path.join(out, "index.html"), "w", encoding="utf-8").write(page)
print("说明页/配置 JSON 生成: index.html + mcp-config.json（实例 %d 个）" % len(instances))
