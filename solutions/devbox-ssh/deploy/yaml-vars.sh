#!/bin/sh
# solutions/devbox-ssh/deploy/yaml-vars.sh —— devbox-ssh.yaml → shell 变量（唯一解析实现）
# 形态参照 scripts/gw-yaml-to-vars.py 语义键→变量映射（扁平双层解析、零第三方依赖）；
# Makefile 与 bats（make test 注入 env）共用本脚本，消双处解析漂移。
#
# 用法: yaml-vars.sh <devbox-ssh.yaml>
# 输出: KEY='value' 行（sh eval 安全单引号形态），含缺省值兜底（配置唯一源仍是 YAML）。
# 支持形态：ports/volumes/components 顶层键=inline {} 或块级缩进条目（二者可并存，块级优先合并）。
set -eu
[ $# -ge 1 ] || { echo "usage: yaml-vars.sh <devbox-ssh.yaml>" >&2; exit 2; }
[ -f "$1" ] || { echo "devbox-ssh.yaml 不存在: $1（make config 从 sample 生成后填写）" >&2; exit 2; }

python3 - "$1" <<'PYEOF'
import re
import shlex
import sys

path = sys.argv[1]
cfg = {}
cur = None
for line in open(path, encoding="utf-8"):
    stripped = line.strip()
    if not stripped or stripped.startswith("#"):
        continue
    m = re.match(r"^([A-Za-z][A-Za-z0-9_]*):\s*(.*)$", line)
    if m:
        cur = m.group(1)
        val = m.group(2).strip()
        cfg[cur] = {} if val == "" else val
        continue
    m = re.match(r'^\s*"?([A-Za-z0-9_-]+)"?\s*:\s*(.+?)\s*$', line)
    if m and isinstance(cfg.get(cur), dict):
        cfg[cur][m.group(1)] = m.group(2).strip().strip("\"'").strip()


def flat(key, default):
    val = cfg.get(key, "")
    if val == "" or val == "{}":
        return default
    return val


def as_dict(key):
    val = cfg.get(key, {})
    if isinstance(val, dict):
        return dict(val)
    out = {}
    if isinstance(val, str) and val.startswith("{") and val.endswith("}"):
        for hk, hv in re.findall(r'"?([A-Za-z0-9_-]+)"?\s*:\s*("?[^,{}"]+"?)', val):
            out[hk] = hv.strip().strip("\"'")
    return out


def as_bool(v):
    return "true" if str(v).strip().lower() in ("true", "yes", "1", "on") else "false"


user = flat("dev_user", "dev") or "dev"
image = flat("image", "")
network = flat("network", "ai-infra-net") or "ai-infra-net"
name = flat("container_name", "devbox-ssh") or "devbox-ssh"
tz = flat("tz", "Asia/Shanghai") or "Asia/Shanghai"
puid = flat("puid", "auto") or "auto"
pgid = flat("pgid", "auto") or "auto"

vols = as_dict("volumes")
work_raw = vols.get("work") or "."
home_vol = vols.get("home") or (name + "-home")

ports = as_dict("ports")
port_pairs = " ".join("%s:%s" % (h.strip(), c.strip()) for h, c in ports.items())

comps = as_dict("components")


def out(key, value):
    print("%s=%s" % (key, shlex.quote(str(value))))


out("DEV_USER", user)
out("IMAGE", image)
out("NETWORK", network)
out("CONTAINER", name)
out("TZ", tz)
out("PUID", puid)
out("PGID", pgid)
out("WORK_DIR_RAW", work_raw)
out("HOME_VOL", home_vol)
out("PORTS", port_pairs)
out("COMP_TAILSCALE", as_bool(comps.get("tailscale", False)))
out("COMP_EASYTIER", as_bool(comps.get("easytier", False)))
out("COMP_CLOUDFLARED", as_bool(comps.get("cloudflared", False)))
PYEOF
