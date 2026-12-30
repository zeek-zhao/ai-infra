#!/bin/sh
# tests/check-e2e.sh —— 生成配置驱动端到端检查（round-46；python 实现输出可靠）
# 前置：容器运行（make up）+ tests/mcp-test.sh + python3
set -u
SOL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CFG="${DEPLOY_CONFIG_YAML:-$SOL_DIR/output/render/mcp-config.json}"
[ -f "$CFG" ] || { echo "[e2e] SKIP: 渲染配置不存在（先 make render）"; exit 0; }

python3 - "$CFG" "$SOL_DIR" <<'PYEOF'
import json, subprocess, sys

cfg = json.load(open(sys.argv[1], encoding="utf-8"))
SOL = sys.argv[2]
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
    import re as _re
    murl = _re.sub(r"https?://[0-9.]+:8888/", "http://127.0.0.1:8889/", url)
    murl = murl.replace("/sse", "/mcp")
    out = run(["sh", SOL + "/tests/mcp-test.sh", murl], timeout=90)
    ok = "FUNCTIONAL-OK" in out
    if ok:
        n_ok += 1
        print(f"  e2e PASS: {name} ({murl})")
    else:
        fails.append(name)
        tail = out.strip().replace("\n", " ")[-120:]
        print(f"  e2e FAIL: {name} ({murl}) —— {tail}")

print(f"[e2e] {n_ok}/{len(servers)} 条目 FUNCTIONAL-OK" + (" ✓" if not fails else f"；失败:{fails}"))
sys.exit(0 if not fails else 1)
PYEOF
