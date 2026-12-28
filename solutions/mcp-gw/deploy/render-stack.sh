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
import os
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
cl += ["\thandle {", '\t\trespond "mcp-gw: 使用 https://<host>:<port>/<station>/<user>/sse 接入" 404', "\t}", "}", ""]
open(os.path.join(out, "Caddyfile"), "w", encoding="utf-8").write("\n".join(cl))

# ── 每实例 env + gerrit 配置文件（0600）──
for station, user, _, env in instances:
    name = "%s-%s" % (station, user)
    if station == "gerrit":
        import json
        gc = {
            "default_gerrit_base_url": env.get("GERRIT_BASE_URL", ""),
            "gerrit_hosts": [
                {
                    "external_url": env.get("GERRIT_BASE_URL", ""),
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
        os.chmod(gp, 0o600)
        env = dict(env)
        env["GERRIT_CONFIG_PATH"] = "/etc/mcp-gw/render/gerrit/%s.json" % user
        env["GERRIT_BASE_URL"] = env.get("GERRIT_BASE_URL", "")
    el = []
    for k in sorted(env):
        v = str(env[k]).replace("'", "'\\''")
        el.append("%s='%s'" % (k, v))
    p = os.path.join(env_dir, name + ".sh")
    open(p, "w", encoding="utf-8").write("\n".join(el) + "\n")
    os.chmod(p, 0o600)
    if station == "gerrit":
        import json
        gc = {
            "default_gerrit_base_url": env.get("GERRIT_BASE_URL", ""),
            "gerrit_hosts": [
                {
                    "external_url": env.get("GERRIT_BASE_URL", ""),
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
        os.chmod(gp, 0o600)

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
