#!/bin/sh
# solutions/mcp-gw/tests/sse-call.sh —— mcp-gw SSE 端点 JSON-RPC 调用器（两阶段：GET /sse 订阅 + POST /message 投递）
#
# 用法: CONTAINER=mcp-gw sse-call.sh <port> <method> [params-json]
#   method=tools/list                          → 返回 tools/list 响应行（data: 后 JSON）
#   method=<工具名> [params-json]              → 返回该工具 tools/call 响应行
#   例: sse-call.sh 8888 tools/list
#       sse-call.sh 8890 get_most_recent_cl '{"user":"me"}'
#       sse-call.sh 8888 search_repositories '{"query":"ai-infra mcp","perPage":1}'
# 前置: 容器内四站 sse 端点（8888 github/8890 gerrit/8891 atlassian/8892 jenkins）
# 输出: 指定 id 的响应行原文（data: 后 JSON）；站未监听时 stderr 报 SSE-FAIL exit 3
set -eu
PORT="${1:?用法: sse-call.sh <port> <method> [params-json] [toolname]}"
METHOD="${2:?缺 method}"
PARAMS="${3:-}"
TOOLNAME="${4:-}"
CONTAINER="${CONTAINER:-mcp-gw}"

docker exec -i \
  -e S_PORT="$PORT" -e S_METHOD="$METHOD" -e S_PARAMS="$PARAMS" -e S_TOOL="$TOOLNAME" \
  "$CONTAINER" sh -s <<'EOF'
curl -sN --max-time 40 "http://127.0.0.1:$S_PORT/sse" > /tmp/ssecall.log 2>/dev/null &
sleep 2
EP=$(grep -o 'data: .*' /tmp/ssecall.log | head -1 | cut -d' ' -f2)
if [ -z "$EP" ]; then
  echo 'SSE-FAIL: 无 endpoint 事件（站未监听/未就绪）' >&2
  exit 3
fi
printf '%s' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"sse-probe","version":"0"}}}' > /tmp/ssecall-r.json
curl -s -X POST -H 'Content-Type: application/json' --data-binary @/tmp/ssecall-r.json "http://127.0.0.1:$S_PORT$EP" -o /dev/null
printf '%s' '{"jsonrpc":"2.0","method":"notifications/initialized"}' > /tmp/ssecall-r.json
curl -s -X POST -H 'Content-Type: application/json' --data-binary @/tmp/ssecall-r.json "http://127.0.0.1:$S_PORT$EP" -o /dev/null
if [ "$S_METHOD" = "tools/list" ]; then
  printf '%s' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' > /tmp/ssecall-r.json
else
  [ -n "$S_PARAMS" ] || S_PARAMS='{}'
  printf '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"%s","arguments":%s}}' "$S_METHOD" "$S_PARAMS" > /tmp/ssecall-r.json
fi
curl -s -X POST -H 'Content-Type: application/json' --data-binary @/tmp/ssecall-r.json "http://127.0.0.1:$S_PORT$EP" -o /dev/null
sleep 3
grep '"id":2' /tmp/ssecall.log | head -1 | sed 's/^data: //'
EOF
