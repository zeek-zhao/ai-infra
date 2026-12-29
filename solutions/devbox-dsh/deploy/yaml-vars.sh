#!/bin/sh
# solutions/devbox-dsh/deploy/yaml-vars.sh —— devbox-dsh.yaml → shell 变量（唯一解析实现）
# 形态沿用 solutions/devbox-ssh/deploy/yaml-vars.sh（gw-yaml-to-vars 语义键→变量映射；
# 扁平双层解析、零第三方依赖）；Makefile 与 bats（make test 注入 env）共用本脚本，
# 消双处解析漂移。新增：dsh 节（version/web_port/profile/home）→ DSH_* 变量。
#
# 用法: yaml-vars.sh <devbox-dsh.yaml>
# 输出: KEY='value' 行（sh eval 安全单引号形态），含缺省值兜底（配置唯一源仍是 YAML）。
# 支持形态：ports 顶层键=inline {} 或块级缩进条目；dsh=块级缩进条目。
set -eu
[ $# -ge 1 ] || { echo "usage: yaml-vars.sh <devbox-dsh.yaml>" >&2; exit 2; }
[ -f "$1" ] || { echo "devbox-dsh.yaml 不存在: $1（make config 从 sample 生成后填写）" >&2; exit 2; }

python3 - "$1" <<'PYEOF'
import re
import shlex
import sys

path = sys.argv[1]
cfg = {}
cur = None
lastkey = None
for line in open(path, encoding="utf-8"):
    stripped = line.strip()
    if not stripped or stripped.startswith("#"):
        continue
    m0 = re.match(r"^\s*-\s*(.+?)\s*$", line)
    if m0 and cur == "dsh" and lastkey in ("plugins", "trusted_hosts"):
        # dsh 列表项（块级 `- "name"  # 注释` 形态）——plugins/trusted_hosts 双列表
        cfg.setdefault("dsh", {}).setdefault(
            "plugins_list" if lastkey == "plugins" else "trusted_hosts_list", [])
        cfg["dsh"]["plugins_list"].append(m0.group(1).split("#", 1)[0].strip().strip('"').strip())
        continue
    m = re.match(r"^([A-Za-z][A-Za-z0-9_]*):\s*(.*)$", line)
    if m:
        cur = m.group(1)
        lastkey = None
        val = m.group(2).strip()
        cfg[cur] = {} if val == "" else val
        continue
    m = re.match(r'^\s*"?([A-Za-z0-9_-]+)"?\s*:\s*(.*)$', line)
    if m and isinstance(cfg.get(cur), dict):
        cfg[cur][m.group(1)] = m.group(2).strip().strip("\"'").strip()
        lastkey = m.group(1)   # 空值键（如 plugins:）也置 lastkey——供列表项归属
    elif m and cur in ("ports", "volumes", "dsh") and isinstance(cfg.get(cur), str):
        # inline {} 形态后跟块级条目（sample 拍板映射注释形态取消注释后 ports: {} 与块级并存）
        # → 转 dict 承接块级（块级条目优先合并，语义同姊妹方案 ports 双形态并存）
        cfg[cur] = {}
        cfg[cur][m.group(1)] = m.group(2).strip().strip("\"'").strip()


def flat(key, default):
    val = cfg.get(key, "")
    if val == "" or val == "{}":
        return default
    return val.strip("\"'")


def as_dict(key):
    val = cfg.get(key, {})
    if isinstance(val, dict):
        return dict(val)
    out = {}
    if isinstance(val, str) and val.startswith("{") and val.endswith("}"):
        for hk, hv in re.findall(r'"?([A-Za-z0-9_-]+)"?\s*:\s*("?[^,{}"]+"?)', val):
            out[hk] = hv.strip().strip("\"'")
    return out


user = flat("dev_user", "dev") or "dev"
image = flat("image", "")
network = flat("network", "ai-infra-net") or "ai-infra-net"
name = flat("container_name", "devbox-dsh") or "devbox-dsh"
tz = flat("tz", "Asia/Shanghai") or "Asia/Shanghai"
puid = flat("puid", "auto") or "auto"
pgid = flat("pgid", "auto") or "auto"
password = flat("user_password", "123")
fb_root = flat("filebrowser_root", "home") or "home"

vols = as_dict("volumes")
work_raw = vols.get("work") or "."
home_vol = vols.get("home") or (name + "-home")

ports = as_dict("ports")
port_pairs = " ".join("%s:%s" % (h.strip(), c.strip()) for h, c in ports.items())

dsh = as_dict("dsh")
dsh_version = str(dsh.get("version", "") or "")
dsh_web_port = str(dsh.get("web_port", "") or "8080") or "8080"
dsh_profile = str(dsh.get("profile", "") or "web") or "web"
dsh_home = str(dsh.get("home", "") or "") or ("/home/%s/.dsh" % user)
dsh_token = str(dsh.get("token", "") or "")
dsh_home_host = str(dsh.get("dsh_home", "") or "") or "dsh-home"
dsh_gateway_authority = str(dsh.get("gateway_authority", "") or "").strip()
dsh_trusted_cfg = dsh.get("trusted_hosts_list") if isinstance(dsh.get("trusted_hosts_list"), list) else []
# 客户端可见端口：ports 中映射到 web_port 的宿主端口（映射形态），否则 web_port 本身
client_port = dsh_web_port
for _h, _c in ports.items():
    if _c.strip() == dsh_web_port:
        client_port = _h.strip()
        break
if dsh_trusted_cfg:
    # 手配条目**必须带端口**（host:port=Host 头字面值）——诊断+矩阵双实锤：会话 cookie
    # 的 authority 载荷与信任集严格比对，裸主机名条目 → 全形态 401/403（含插件会话
    # 形态——插件会话按 authority 域绑定，不跨域）。含端口条目原样保留
    def _norm_authority(x):
        x = str(x).strip()
        if not x:
            return ""
        return x if ":" in x else "%s:%s" % (x, client_port)
    dsh_trusted = " ".join(_norm_authority(x) for x in dsh_trusted_cfg if _norm_authority(x))
else:
    # 渲染期自动推导（默认）：localhost/127.0.0.1/LAN_IP × 客户端可见端口
    # （ports 映射宿主端口优先）+ gateway_authority（如配置，须带端口）
    import subprocess
    try:
        lan_ip = subprocess.check_output(["hostname", "-I"], text=True).split()[0]
    except Exception:
        lan_ip = ""
    items = ["localhost:%s" % client_port, "127.0.0.1:%s" % client_port]
    if lan_ip:
        items.append("%s:%s" % (lan_ip, client_port))
    if dsh_gateway_authority:
        ga = dsh_gateway_authority
        items.append(ga if ":" in ga else "%s:443" % ga)
    dsh_trusted = " ".join(items)
plugins_list = dsh.get("plugins_list") if isinstance(dsh.get("plugins_list"), list) else []
dsh_plugins = " ".join(str(x) for x in plugins_list)


def out(key, value):
    print("%s=%s" % (key, shlex.quote(str(value))))


out("DEV_USER", user)
out("IMAGE", image)
out("NETWORK", network)
out("CONTAINER", name)
out("TZ", tz)
out("PUID", puid)
out("PGID", pgid)
out("USER_PASSWORD", password)
out("FB_ROOT_RAW", fb_root)
out("WORK_DIR_RAW", work_raw)
out("HOME_VOL", home_vol)
out("PORTS", port_pairs)
out("DSH_VERSION", dsh_version)
out("DSH_WEB_PORT", dsh_web_port)
out("DSH_PROFILE", dsh_profile)
out("DSH_HOME_DIR", dsh_home)
out("DSH_TOKEN_CFG", dsh_token)
out("DSH_PLUGINS", dsh_plugins)
out("DSH_HOME_HOST_RAW", dsh_home_host)
out("DSH_TRUSTED_HOSTS", dsh_trusted)
PYEOF
