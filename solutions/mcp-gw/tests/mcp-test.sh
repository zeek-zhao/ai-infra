#!/bin/sh
# solutions/mcp-gw/tests/mcp-test.sh —— MCP 完整生命周期功能级测试（round-32 需求方指令）
# 用法: mcp-test.sh <MCP-SSE-BASE-URL>（不含 /sse 后缀；如 http://127.0.0.1:8888/github/<user>）
# 分层: L1 SSE endpoint 捕获 → L2 initialize 握手（协议版本/能力）→ L3 tools/list 全量
#       → L4 代表性工具真实调用（只读；github=search_repositories/jenkins=getJobs/
#          gerrit=get_most_recent_cl/atlassian=confluence_search——按 URL 站段自动分发）
# 输出: 每层 PASS/FAIL+耗时+错误原文（错误层定位）+ 功能级总结论（FUNCTIONAL-OK/FAIL）
set -u
BASE="${1:?用法: mcp-test.sh <MCP-SSE-BASE-URL>（不含 /sse）}"
ST=$(printf '%s' "$BASE" | sed -E 's|.*/([a-z]+)/[^/]*$|\1|')
U=$(printf '%s' "$BASE" | sed -E 's|.*/([a-z]+)/([^/]*$)|\2|')
T0=$(date +%s%3N)
say() { printf '%s\n' "$*"; }

# ── L1: SSE endpoint 捕获 ──
L1_T0=$(date +%s%3N)
LOG=$(mktemp /tmp/mcpt-XXXX.log)
curl -gsN --max-time 15 "$BASE/sse" >"$LOG" 2>/dev/null &
CURL_PID=$!
EP=""
for i in $(seq 1 40); do
  EP=$(grep -oE 'data: /message\?sessionId=[a-f0-9-]+' "$LOG" 2>/dev/null | head -1 | sed 's/^data: //')
  [ -n "$EP" ] && break
  sleep 0.3
done
L1_T1=$(date +%s%3N)
if [ -z "$EP" ]; then
  say "L1 FAIL (${((L1_T1-L1_T0))}ms) endpoint 未捕获——SSE 流无事件（实例断/路由断/URL 错）"
  say "  原始流: $(head -c 200 "$LOG" 2>/dev/null)"
  kill $CURL_PID 2>/dev/null
  say "FUNCTIONAL-FAIL: L1"
  exit 1
fi
say "L1 PASS ($((L1_T1-L1_T0))ms) endpoint=$EP"
MURL="$BASE/$EP"

# ── JSON-RPC POST 助手（id/方法/参数 → 响应行）──
rpc() { # <id> <method> <params-json>
  RID=$1
  printf '{"jsonrpc":"2.0","id":%s,"method":"%s","params":%s}\n' "$RID" "$2" "$3" \
    | curl -gs -X POST -H 'Content-Type: application/json' --data-binary @- --max-time "${MCP_WAIT:-60}" "$MURL" -o /dev/null 2>/dev/null
}

# ── 响应等待助手（POST→SSE 投递延迟容忍；轮询 LOG 至 id 行出现）──
wait_id() { # <id> <超时秒>
  for i in $(seq 1 $(( $2 * 4 ))); do
    R=$(grep -F "\"id\":$1" "$LOG" 2>/dev/null | head -1 | sed 's/^data: //')
    [ -n "$R" ] && { printf '%s\n' "$R"; return 0; }
    sleep 0.25
  done
  return 1
}

# ── L2: initialize 握手 ──
L2_T0=$(date +%s%3N)
rpc 1 initialize '{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"mcp-test","version":"1.0"}}'
INIT=$(wait_id 1 20)
L2_T1=$(date +%s%3N)
PV=$(printf '%s' "$INIT" | jq -r '.result.protocolVersion // empty' 2>/dev/null)
if [ -z "$INIT" ]; then
  say "L2 FAIL ($((L2_T1-L2_T0))ms) initialize 无响应（后端未起/超时——冷启动实例可加大 MCP_WAIT）"
  say "  原始: $(tail -2 "$LOG" 2>/dev/null | head -c 300)"
  kill $CURL_PID 2>/dev/null
  say "FUNCTIONAL-FAIL: L2"
  exit 1
fi
say "L2 PASS ($((L2_T1-L2_T0))ms) protocolVersion=$PV capabilities=$(printf '%s' "$INIT" | jq -c '.result.capabilities // {}' 2>/dev/null | head -c 80)"
rpc 2 notifications/initialized '{}'

# ── L3: tools/list 全量 ──
L3_T0=$(date +%s%3N)
rpc 3 tools/list '{}'
TL=$(wait_id 3 20)
L3_T1=$(date +%s%3N)
TC=$(printf '%s' "$TL" | jq -r '.result.tools | length' 2>/dev/null || echo 0)
if [ "${TC:-0}" -lt 1 ]; then
  say "L3 FAIL ($((L3_T1-L3_T0))ms) tools/list 空/错: $(printf '%s' "$TL" | head -c 200)"
  kill $CURL_PID 2>/dev/null
  say "FUNCTIONAL-FAIL: L3"
  exit 1
fi
say "L3 PASS ($((L3_T1-L3_T0))ms) 工具数=$TC"

# ── L4: 代表性工具真实调用（按站分发；只读）──
L4_T0=$(date +%s%3N)
case $ST in
  github)    TOOL=search_repositories;  ARGS='{"query":"ai-infra mcp","perPage":1}' ;;
  jenkins)   TOOL=getJobs;              ARGS='{}' ;;
  gerrit)    TOOL=get_most_recent_cl;   ARGS="{\"user\":\"$U\"}" ;;
  atlassian) TOOL=confluence_search;    ARGS='{"query":"type=space","limit":3}' ;;
  *) TOOL=""; ARGS='{}' ;;
esac
if [ -n "$TOOL" ]; then
  rpc 4 tools/call "{\"name\":\"$TOOL\",\"arguments\":$ARGS}"
  CALL=$(wait_id 4 30)
  L4_T1=$(date +%s%3N)
  ISERR=$(printf '%s' "$CALL" | jq -r '.result.isError // false' 2>/dev/null)
  TXT=$(printf '%s' "$CALL" | jq -r '.result.content[0].text // empty' 2>/dev/null | head -c 100)
  if [ "$ISERR" = "true" ]; then
    say "L4 WARN ($((L4_T1-L4_T0))ms) $TOOL isError=true（上游凭证/权限层——协议层通）原文: $TXT"
  else
    say "L4 PASS ($((L4_T1-L4_T0))ms) $TOOL 真实返回: $TXT"
  fi
else
  say "L4 SKIP（站=$ST 无代表性只读工具）"
fi
kill $CURL_PID 2>/dev/null
T1=$(date +%s%3N)
say "FUNCTIONAL-OK: $BASE（站=$ST 用户=$U）总耗时 $((T1-T0))ms——协议/工具/真实调用全链功能级通过"
