#!/bin/sh
# solutions/mcp-gw/tests/sse-call.sh —— mcp-gw SSE 接入 URL JSON-RPC 调用器（v3 单端口 HTTPS）
#
# 用法: sse-call.sh <sse-base-url> <method> [params-json]
#   <sse-base-url> = https://<宿主IP>:<口>/<station>/<user>（不含 /sse 后缀）
#   method=tools/list                          → 返回 tools/list 响应行（data: 后 JSON）
#   method=<工具名> [params-json]              → 返回该工具 tools/call 响应行
#   例: sse-call.sh https://127.0.0.1:8888/github/alice tools/list
#       sse-call.sh https://127.0.0.1:8888/gerrit/alice get_most_recent_cl '{"user":"alice"}'
# 自签: -k 形态（导入 mcp-gw.crt 信任后可去 -k—— USAGE §②）
# 输出: 指定 id 的响应行原文（data: 后 JSON）；端点不通 stderr 报 SSE-FAIL exit 3
set -eu
BASE="${1:?用法: sse-call.sh <sse-base-url> <method> [params-json]}"
METHOD="${2:?缺 method}"
PARAMS="${3:-}"
LOG="$(mktemp /tmp/ssecall-XXXXXX.log)"
RJSON="$(mktemp /tmp/ssecall-r-XXXXXX.json)"
trap 'rm -f "$LOG" "$RJSON"' EXIT

curl -gskN --max-time 40 "$BASE/sse" > "$LOG" 2>/dev/null &
CPID=$!
sleep 2
EP=$(grep -o 'data: .*' "$LOG" | head -1 | cut -d' ' -f2)
[ -n "$EP" ] || { echo 'SSE-FAIL: 无 endpoint 事件（站未监听/路径错/证书问题）' >&2; exit 3; }
SID=$(printf '%s' "$EP" | grep -o 'sessionId=[^& ]*' | head -1)
MURL="$BASE/message${SID:+?$SID}"
post() {
  printf '%s' "$1" > "$RJSON"
  curl -gsk -X POST -H 'Content-Type: application/json' --data-binary @"$RJSON" "$MURL" -o /dev/null
}
post '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"sse-probe","version":"0"}}}'
post '{"jsonrpc":"2.0","method":"notifications/initialized"}'
if [ "$METHOD" = "tools/list" ]; then
  post '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
else
  printf '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"%s","arguments":%s}}' "$METHOD" "$PARAMS" > "$RJSON"
  post "$(cat "$RJSON")"
fi
sleep 3
kill "$CPID" 2>/dev/null || true
grep '"id":2' "$LOG" | head -1 | sed 's/^data: //'
