#!/bin/sh
# tests/check-e2e.sh —— 生成配置驱动端到端检查（python 实现——JSON 内容直传零路径歧义）
# 前置：容器运行（make up）+ tests/mcp-test.sh
set -u
SOL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CFG_JSON=$(docker exec mcp-gw cat /etc/mcp-gw/render/mcp-config.json 2>/dev/null)
[ -n "$CFG_JSON" ] || { echo "[e2e] SKIP: 部署容器配置不可读（先 make up）"; exit 0; }

CFG_JSON="$CFG_JSON" SOL="$SOL_DIR" python3 -c '
import json, os, subprocess, sys
cfg = json.loads(os.environ["CFG_JSON"])
SOL = os.environ["SOL"]
servers = cfg.get("mcpServers", {})
if not servers:
    print("[e2e] 配置条目空")
    sys.exit(0)

def run(cmd, timeout=90):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.stdout
    except Exception as e:
        return f"ERR:{e}"

n_ok = 0
fails = []
for name, entry in servers.items():
    url = entry.get("url", "")
    # 发布口动态实查（docker port 80——零硬编码；端口迁移形态跟随）
    pub = subprocess.run(["docker", "port", "mcp-gw", "80"], capture_output=True, text=True).stdout
    hp = pub.strip().split(":")[-1] if pub.strip() else "8889"
    murl = url.replace(":8888/", f":{hp}/")
    murl = murl.replace("/sse", "/mcp")
    out = run(["sh", SOL + "/tests/mcp-test.sh", murl])
    ok = "FUNCTIONAL-OK" in out
    if ok:
        n_ok += 1
        print(f"  e2e PASS: {name}")
    else:
        fails.append(name)
        tail = out.strip().replace("\n", " ")[-100:]
        print(f"  e2e FAIL: {name} ({murl}) {tail}")

print(f"[e2e] {n_ok}/{len(servers)} FUNCTIONAL-OK" + (" ✓" if not fails else f"；失败:{fails}"))
sys.exit(0 if not fails else 1)
'
