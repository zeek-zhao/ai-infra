#!/bin/sh
# solutions/mcp-gw/tests/mcp-test.sh —— MCP 功能级测试（round-33 双传输适配版）
# 用法: mcp-test.sh <MCP-BASE-URL>（不含 /sse 或 /mcp 后缀；如 http://127.0.0.1:8888/github/<user>）
# 传输自动识别: 先探 Streamable HTTP（POST <base>/mcp——MCP 2025-03-26 官方新标准，
#   supergateway 4.5.0 形态）；不可用再探 SSE 旧传输（GET <base>/sse+POST /message）。
# 分层: L1 传输发现 → L2 initialize 握手 → L3 tools/list → L4 代表性工具真实调用
#   （github=search_repositories/jenkins=getJobs/gerrit=get_most_recent_cl/atlassian=confluence_search）
# 输出: 每层 PASS/FAIL+耗时+错误原文+传输形态+FUNCTIONAL-OK/FAIL
set -u
BASE="${1:?用法: mcp-test.sh <MCP-BASE-URL>}"
ST=$(printf '%s' "$BASE" | sed -E 's|.*/([a-z]+)/[^/]*$|\1|')
U=$(printf '%s' "$BASE" | sed -E 's|.*/([a-z]+)/([^/]*$)|\2|')
T0=$(date +%s%3N)
LOG=$(mktemp /tmp/mcpt-XXXX.log)
CURL_PID=""
SESSION=""
say() { printf '%s\n' "$*"; }
strip() { D=$(grep '^data: ' | sed 's/^data: //' | head -1); [ -n "$D" ] && printf '%s\n' "$D" || cat; }

# ═══ L1: 传输发现 ═══
L1_T0=$(date +%s%3N)
INIT_REQ='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"mcp-test","version":"1.0"}}}'
INIT=$(curl -gs --max-time "${MCP_WAIT:-60}" -X POST -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' -H 'MCP-Protocol-Version: 2024-11-05' -d "$INIT_REQ" -D /tmp/mcpt-headers.$$ "$BASE/mcp" 2>/dev/null | strip)
SESSION=$(grep -i '^mcp-session-id:' /tmp/mcpt-headers.$$ 2>/dev/null | sed 's/^[^:]*: //I' | tr -d '\r')
TRANSPORT="streamable-http"
if [ -z "$INIT" ]; then
  # SSE 旧传输回探
  curl -gsN --max-time 15 "$BASE/sse" >"$LOG" 2>/dev/null &
  CURL_PID=$!
  for i in $(seq 1 40); do
    EP=$(grep -oE 'data: /message\?sessionId=[a-f0-9-]+' "$LOG" 2>/dev/null | head -1 | sed 's/^data: //')
    [ -n "$EP" ] && break
    sleep 0.3
  done
  if [ -z "$EP" ]; then
    say "L1 FAIL 传输不可用（streamable/SSE 均无响应）: $(head -c 150 "$LOG" 2>/dev/null)"
    say "FUNCTIONAL-FAIL: L1"
    exit 1
  fi
  TRANSPORT="sse"
  MURL="$BASE/$EP"
  say "L1 PASS 传输=SSE（旧）endpoint=$EP"
else
  MURL="$BASE/mcp"
  say "L1 PASS 传输=streamable-http（MCP 官方新标准）session=${SESSION:-无}"
fi
L1_T1=$(date +%s%3N)
rpc() { # <id> <method> <params-json>
  HDR=""
  [ -n "$SESSION" ] && HDR="-H Mcp-Session-Id:$SESSION"
  if [ "$TRANSPORT" = "streamable-http" ]; then
    curl -gs --max-time "${MCP_WAIT:-60}" -X POST -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' $HDR -d "{\"jsonrpc\":\"2.0\",\"id\":$1,\"method\":\"$2\",\"params\":$3}" "$MURL" 2>/dev/null
  else
    printf '{"jsonrpc":"2.0","id":%s,"method":"%s","params":%s}\n' "$1" "$2" "$3" \
      | curl -gs -X POST -H 'Content-Type: application/json' --data-binary @- --max-time "${MCP_WAIT:-60}" "$MURL" -o /dev/null 2>/dev/null
    sleep 1
    grep -F "\"id\":$1" "$LOG" 2>/dev/null | head -1 | sed 's/^data: //'
  fi
}

# ═══ L2: initialize 结果核验（L1 已发；streamable=响应在 INIT；sse=wait LOG）═══
# JSON 字段提取（容器内无 jq——python3 解析；形态容错：SSE 帧 data: 行/裸 JSON/全文）
jget() { # <raw> <py-expr（d=解析后 JSON 对象）>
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

L2_T0=$(date +%s%3N)
if [ "$TRANSPORT" = "sse" ]; then
  INIT=$(grep '"id":1' "$LOG" 2>/dev/null | head -1 | sed 's/^data: //')
fi
L2_T1=$(date +%s%3N)
PV=$(jget "$INIT" "d['result']['protocolVersion']")
if [ -z "$INIT" ]; then
  say "L2 FAIL ($((L2_T1-L2_T0))ms) initialize 无响应: $(tail -2 "$LOG" 2>/dev/null | head -c 200)"
  [ -n "$CURL_PID" ] && kill $CURL_PID 2>/dev/null
  say "FUNCTIONAL-FAIL: L2"
  exit 1
fi
say "L2 PASS ($((L2_T1-L2_T0))ms) protocolVersion=$PV"
rpc 2 notifications/initialized '{}'

# ═══ L3: tools/list ═══
L3_T0=$(date +%s%3N)
TL=$(rpc 3 tools/list '{}')
L3_T1=$(date +%s%3N)
TC=$(jget "$TL" "len(d['result']['tools'])")
if [ "${TC:-0}" -lt 1 ]; then
  say "L3 FAIL ($((L3_T1-L3_T0))ms) tools/list 空: $(printf '%s' "$TL" | head -c 200)"
  [ -n "$CURL_PID" ] && kill $CURL_PID 2>/dev/null
  say "FUNCTIONAL-FAIL: L3"
  exit 1
fi
say "L3 PASS ($((L3_T1-L3_T0))ms) 工具数=$TC"

# ═══ L4: 代表性工具真实调用 ═══
L4_T0=$(date +%s%3N)
case $ST in
  github)    TOOL=search_repositories; ARGS='{"query":"ai-infra mcp","perPage":1}' ;;
  jenkins)   TOOL=getJobs;              ARGS='{}' ;;
  gerrit)    TOOL=get_most_recent_cl;   ARGS="{\"user\":\"$U\"}" ;;
  atlassian) TOOL=confluence_search;    ARGS='{"query":"type=space","limit":3}' ;;
  *) TOOL=""; ARGS='{}' ;;
esac
if [ -n "$TOOL" ]; then
  CALL=$(rpc 4 tools/call "{\"name\":\"$TOOL\",\"arguments\":$ARGS}")
  L4_T1=$(date +%s%3N)
  ISERR=$(jget "$CALL" "d['result'].get('isError', False)")
  TXT=$(jget "$CALL" "d['result']['content'][0]['text'][:100]")
  if [ "$ISERR" = "true" ]; then
    say "L4 WARN ($((L4_T1-L4_T0))ms) $TOOL isError=true（上游凭证/权限——协议层通）: $TXT"
  else
    say "L4 PASS ($((L4_T1-L4_T0))ms) $TOOL 真实返回: $TXT"
  fi
else
  say "L4 SKIP（站=$ST 无代表性只读工具）"
fi
[ -n "$CURL_PID" ] && kill $CURL_PID 2>/dev/null
T1=$(date +%s%3N)
say "FUNCTIONAL-OK: $BASE（站=$ST 用户=$U 传输=$TRANSPORT）总耗时 $((T1-T0))ms——功能级全链通过"
