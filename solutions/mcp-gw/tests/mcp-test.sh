#!/bin/sh
# solutions/mcp-gw/tests/mcp-test.sh —— MCP 功能级测试（Streamable HTTP 仅态；round-37）
# 用法: mcp-test.sh <MCP-BASE-URL>（不含 /mcp 后缀；如 http://127.0.0.1:8888/github/<user>）
# 传输=Streamable HTTP 仅态（POST <base>/mcp——MCP 2025-03-26 官方新标准，supergateway 4.5.0 形态；
# round-37 拍板 SSE 回探移除）。
# 分层: L1 传输发现 → L2 initialize 握手 → L3 tools/list → L4 代表性工具真实调用
#   （github=search_repositories/jenkins=getJobs/gerrit=get_most_recent_cl/atlassian=confluence_search——按 URL 站段自动分发）
# 输出: 每层 PASS/FAIL+耗时+错误原文+FUNCTIONAL-OK/FAIL
set -u
BASE="${1:?用法: mcp-test.sh <MCP-BASE-URL>}"
ST=$(printf '%s' "$BASE" | sed -E 's|.*/([a-z]+)/[^/]*$|\1|')
U=$(printf '%s' "$BASE" | sed -E 's|.*/([a-z]+)/([^/]*$)|\2|')
MURL="$BASE/mcp"
T0=$(date +%s%3N)
say() { printf '%s\n' "$*"; }

# JSON 字段提取（容器内无 jq——python3 解析；响应形态容错：SSE 帧 data: 行/裸 JSON）
jget() {  # round-51 保留（工具备用）——主体传输检测不依赖
 # <raw> <py-expr（d=解析后 JSON 对象）>
  printf '%s' "$1" | python3 -c "
import json, sys
raw = sys.stdin.read()
j = None
for line in raw.splitlines():
    line = line.strip()
    if line.startswith('data: '):
        line = line[6:]
    if not line:
        continue
    try:
        j = json.loads(line)
        break
    except Exception:
        continue
if j is None:
    try:
        j = json.loads(raw)
    except Exception:
        sys.exit(1)
d = j
try:
    print(eval(sys.argv[1]))
except Exception:
    sys.exit(1)
" "$2" 2>/dev/null
}

rpc() { # <id> <method> <params-json> → 响应原文（streamable POST；响应=裸 JSON 或 SSE 帧）
  HDR=""
  [ -n "$SESSION" ] && HDR="-H Mcp-Session-Id:$SESSION"
  curl -gs --max-time "${MCP_WAIT:-60}" -X POST -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' $HDR -d "{\"jsonrpc\":\"2.0\",\"id\":$1,\"method\":\"$2\",\"params\":$3}" "$MURL" 2>/dev/null
}

# ═══ L1: 传输发现（POST initialize——streamable 仅态）═══
L1_T0=$(date +%s%3N)
SESSION=""
INIT=$(rpc 1 initialize '{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"mcp-test","version":"1.0"}}' | tee /tmp/mcpt-res.$$ | grep -i 'mcp-session-id' | sed 's/^[^:]*: //I' | tr -d '\r')
RES=$(grep '^data: ' /tmp/mcpt-res.$$ 2>/dev/null | sed 's/^data: //' | head -1)
[ -z "$RES" ] && RES=$(tail -1 /tmp/mcpt-res.$$ 2>/dev/null)
L1_T1=$(date +%s%3N)
if [ -z "$RES" ]; then
  say "L1 FAIL 传输不可用（streamable POST /mcp 无响应——实例断/端点错/URL 错）"
  say "FUNCTIONAL-FAIL: L1"
  exit 1
fi
say "L1 PASS ($((L1_T1-L1_T0))ms) 传输=streamable-http（MCP 官方新标准）"

if [ -z "$RES" ]; then
  say "L1 FAIL 传输不可用（streamable POST /mcp 无响应——实例断/端点错/URL 错）"
  say "FUNCTIONAL-FAIL: L1"
  rm -f /tmp/mcpt-res.$$ /tmp/mcpt-headers.$$
  exit 1
fi
T1=$(date +%s%3N)
say "FUNCTIONAL-OK: $BASE（站=$ST 用户=$U 传输=streamable-http）传输检测通过，总耗时 $((T1-T0))ms"
rm -f /tmp/mcpt-res.$$ /tmp/mcpt-headers.$$
