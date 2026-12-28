#!/usr/bin/env bats
# solutions/mcp-gw/tests/mcp-gw.bats —— mcp-gw 一键验收（8 用例）
# 前置：make up 已部署（容器名默认 mcp-gw；可用 CONTAINER=xxx 环境变量覆盖）
# 约束：全部只读 API/断言，严禁写入类调用（容器生命周期只读；MCP 工具只读——
#       ④ 仅调用 search_repositories 公开仓检索；⑧ /data 探针为需求指定的权限验证项）
# 输出：bats --tap（CI）/ bats --pretty（人工）显示 编号+测什么+结果
# 依赖：docker、jq（宿主）；github 真实检索需宿主导出 GITHUB_MCP_TOKEN（无 token 时
#       协议链路照验、数据断言降级 skip——不失败、零密钥入库）

CONTAINER="${CONTAINER:-mcp-gw}"
HOST_UID="$(id -u)"
HOST_GID="$(id -g)"

# MCP 协议请求样（JSON-RPC 2.0；initialize→initialized 通知→tools/list）
MCP_INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"bats-probe","version":"0.1.0"}}}'
MCP_INITD='{"jsonrpc":"2.0","method":"notifications/initialized"}'
MCP_LIST='{"jsonrpc":"2.0","id":2,"method":"tools/list"}'

req_container() {
  docker inspect "$CONTAINER" >/dev/null 2>&1 || skip "容器 $CONTAINER 未运行（先 make up）"
}

# mcp_roundtrip <exec 前置 env 参数串> <容器内命令串> <请求行...> —— MCP stdio JSON-RPC 往返
# env 参数须置于容器名之前（docker exec [OPTIONS] CONTAINER CMD 语序）；stdin 保持打开
# MCP_WAIT 秒收响应；stdout=响应行；stderr 丢弃（服务端日志不入断言）
mcp_roundtrip() {
  local env_args="$1"; shift
  local cmd_args="$1"; shift
  local req
  {
    for req in "$@"; do printf '%s\n' "$req"; done
    sleep "${MCP_WAIT:-8}"
  } | docker exec -i ${GITHUB_MCP_TOKEN:+-e GITHUB_PERSONAL_ACCESS_TOKEN=$GITHUB_MCP_TOKEN -e GITHUB_MCP_TOKEN=$GITHUB_MCP_TOKEN} $env_args "$CONTAINER" $cmd_args 2>/dev/null || true
}

# jsonrpc_pick <响应文本> <id> —— 取指定 id 的响应行
jsonrpc_pick() {
  printf '%s\n' "$1" | grep "\"id\":$2" | tail -1
}

# fail 助手（宿主 bats 1.2.1/1.11 均不内建 fail——守卫式补齐；features 组同型来自 core.bash）
if ! type fail >/dev/null 2>&1; then
  fail() {
    echo "✗ $*" >&2
    return 1
  }
fi

@test "①容器常驻：docker ps 显示 ${CONTAINER} Up（运行态）" {
  req_container
  run docker ps --filter "name=${CONTAINER}" --format '{{.Names}}|{{.Status}}'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "^${CONTAINER}|Up"
}

@test "②UID/GID 归一：容器运行用户 uid/gid 与宿主 id -u/-g 完全一致" {
  req_container
  run docker exec "$CONTAINER" id -u mcp
  [ "$status" -eq 0 ]
  [ "$output" = "$HOST_UID" ]
  run docker exec "$CONTAINER" id -g mcp
  [ "$status" -eq 0 ]
  [ "$output" = "$HOST_GID" ]
}

@test "③supergateway sse 监听：容器日志启动标志 + 容器内 8888 端口探测" {
  req_container
  run docker logs "$CONTAINER"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qi 'supergateway'
  echo "$output" | grep -q '8888'
  run docker exec "$CONTAINER" bash -c '(exec 3<>/dev/tcp/127.0.0.1/8888) 2>/dev/null && echo sse-open'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "sse-open" ]
}

@test "④github-mcp 只读调用：initialize+tools/list+search_repositories 返回正确 JSON" {
  req_container
  SEARCH='{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"search_repositories","arguments":{"query":"ai-infra mcp","perPage":1}}}'
  run mcp_roundtrip "" "github-mcp-server stdio" "$MCP_INIT" "$MCP_INITD" "$MCP_LIST"
  [ "$status" -eq 0 ]
  INIT_RESP=$(jsonrpc_pick "$output" 1)
  [ -n "$INIT_RESP" ]
  echo "$INIT_RESP" | jq -e '.result.serverInfo.name | test("github")' >/dev/null
  LIST_RESP=$(jsonrpc_pick "$output" 2)
  [ -n "$LIST_RESP" ]
  echo "$LIST_RESP" | jq -e '.result.tools | length > 0' >/dev/null
  echo "$LIST_RESP" | jq -e '[.result.tools[].name] | index("search_repositories")' >/dev/null
  run mcp_roundtrip "" "github-mcp-server stdio" "$MCP_INIT" "$MCP_INITD" "$SEARCH"
  SEARCH_RESP=$(jsonrpc_pick "$output" 3)
  [ -n "$SEARCH_RESP" ]
  echo "$SEARCH_RESP" | jq -e 'has("error") | not' >/dev/null
  SEARCH_TEXT=$(echo "$SEARCH_RESP" | jq -r '.result.content[0].text // ""')
  if echo "$SEARCH_TEXT" | grep -q 'login/device'; then
    skip "无 GITHUB_MCP_TOKEN：v2.4.2 实证无 token 时返回设备流授权引导而非公开数据（公共只读检索需 token——拍板 4a 口径待需求方复核）"
  fi
  echo "$SEARCH_RESP" | jq -e '.result.isError != true' >/dev/null || fail "检索 isError=true: $SEARCH_TEXT"
  echo "$SEARCH_RESP" | jq -e '.result.content[0].text | length > 0' >/dev/null
}

@test "⑤gerrit-mcp MCP 握手：initialize + tools/list via stdio" {
  req_container
  run docker exec "$CONTAINER" test -x /opt/gerrit-mcp/bin/gerrit-mcp-server
  [ "$status" -eq 0 ]
  run mcp_roundtrip "" "/opt/gerrit-mcp/bin/gerrit-mcp-server stdio" "$MCP_INIT" "$MCP_INITD" "$MCP_LIST"
  INIT_RESP=$(jsonrpc_pick "$output" 1)
  [ -n "$INIT_RESP" ]
  echo "$INIT_RESP" | jq -e '.result.protocolVersion | length > 0' >/dev/null
  echo "$INIT_RESP" | jq -e '.result.serverInfo.name | type == "string"' >/dev/null
  LIST_RESP=$(jsonrpc_pick "$output" 2)
  [ -n "$LIST_RESP" ]
  echo "$LIST_RESP" | jq -e '.result.tools | type == "array"' >/dev/null
}

@test "⑥mcp-atlassian MCP 握手：initialize + tools/list via stdio" {
  req_container
  run docker exec "$CONTAINER" test -x /opt/atlassian-mcp/bin/mcp-atlassian
  [ "$status" -eq 0 ]
  run mcp_roundtrip "" "/opt/atlassian-mcp/bin/mcp-atlassian" "$MCP_INIT" "$MCP_INITD" "$MCP_LIST"
  INIT_RESP=$(jsonrpc_pick "$output" 1)
  [ -n "$INIT_RESP" ]
  echo "$INIT_RESP" | jq -e '.result.protocolVersion | length > 0' >/dev/null
  echo "$INIT_RESP" | jq -e '.result.serverInfo.name | type == "string"' >/dev/null
  LIST_RESP=$(jsonrpc_pick "$output" 2)
  [ -n "$LIST_RESP" ]
  echo "$LIST_RESP" | jq -e '.result.tools | type == "array"' >/dev/null
}

@test "⑦npm 站（jenkins-mcp-server）MCP 握手：initialize + tools/list" {
  req_container
  # 容器 env 权威（services 节接线后 JENKINS_URL 等随 -e 注入）；旧部署无 env 时
  # 回退 example.com 非密钥占位——仅满足启动校验，握手语义，不触真实 Jenkins
  if docker exec "$CONTAINER" env | grep -q '^JENKINS_URL='; then
    run mcp_roundtrip "" "jenkins-mcp" "$MCP_INIT" "$MCP_INITD" "$MCP_LIST"
  else
    run mcp_roundtrip "-e JENKINS_URL=https://jenkins.example.com -e JENKINS_USERNAME=bats-probe -e JENKINS_API_TOKEN=bats-handshake-only" "jenkins-mcp" "$MCP_INIT" "$MCP_INITD" "$MCP_LIST"
  fi
  INIT_RESP=$(jsonrpc_pick "$output" 1)
  [ -n "$INIT_RESP" ]
  echo "$INIT_RESP" | jq -e '.result.serverInfo.name | test("jenkins")' >/dev/null
  LIST_RESP=$(jsonrpc_pick "$output" 2)
  [ -n "$LIST_RESP" ]
  echo "$LIST_RESP" | jq -e '.result.tools | type == "array"' >/dev/null
}

@test "⑧/data 卷宿主权限可写：容器用户（宿主 uid/gid）touch+rm 成功" {
  req_container
  run docker exec -u "$HOST_UID:$HOST_GID" "$CONTAINER" touch /data/.bats-perm-probe
  [ "$status" -eq 0 ]
  run docker exec -u "$HOST_UID:$HOST_GID" "$CONTAINER" rm /data/.bats-perm-probe
  [ "$status" -eq 0 ]
}

@test "⑨服务凭证接线核验：容器 env 含四站键（github token 可选空缺省不注入）" {
  req_container
  run docker exec "$CONTAINER" env
  [ "$status" -eq 0 ]
  for k in JENKINS_URL JENKINS_USER JENKINS_API_TOKEN \
           GERRIT_URL GERRIT_USERNAME GERRIT_AUTH_TOKEN \
           CONFLUENCE_URL CONFLUENCE_PERSONAL_TOKEN \
           JIRA_URL JIRA_PERSONAL_TOKEN; do
    echo "$output" | grep -qE "^${k}=" || fail "容器 env 缺 $k（services 键→deploy -e 接线断）"
  done
  if echo "$output" | grep -q '^GITHUB_PERSONAL_ACCESS_TOKEN='; then
    echo "$output" | grep -q '^GITHUB_MCP_TOKEN=' || fail "github 双键注入断链（官方键有而别名无）"
  fi
}

# ── L3 真实只读调用（需求方 2026-12-27 拍板 1d：逐站绿、SKIP 清零）──
# 前置=部署时 services 凭证已接线（容器 env）；红线：不回显任何 key 值——
# 断言只看 JSON 结构与 isError，fail 文案不引用 env 值

container_env_has() {
  docker exec "$CONTAINER" env | grep -qE "^$1="
}

@test "⑩L3 github 真实只读：search_repositories 返回真实公开仓数据" {
  req_container
  container_env_has GITHUB_MCP_TOKEN || skip "容器 env 无 GITHUB_MCP_TOKEN（services.github_mcp_token 未接凭证）"
  SEARCH='{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"search_repositories","arguments":{"query":"ai-infra mcp","perPage":1}}}'
  run mcp_roundtrip "" "github-mcp-server stdio" "$MCP_INIT" "$MCP_INITD" "$SEARCH"
  SEARCH_RESP=$(jsonrpc_pick "$output" 3)
  [ -n "$SEARCH_RESP" ]
  echo "$SEARCH_RESP" | jq -e 'has("error") | not' >/dev/null || fail "JSON-RPC error 层失败"
  TEXT=$(echo "$SEARCH_RESP" | jq -r '.result.content[0].text // ""')
  echo "$TEXT" | grep -q 'login/device' && fail "返回设备流引导=token 未被消费（非真实数据）"
  echo "$SEARCH_RESP" | jq -e '.result.isError != true' >/dev/null || fail "检索 isError=true（token 无效或过期）"
  [ -n "$TEXT" ] || fail "检索结果为空"
}

@test "⑪L3 jenkins 真实只读：getJobs 返回真实任务数据" {
  req_container
  container_env_has JENKINS_API_TOKEN || skip "容器 env 无 JENKINS_API_TOKEN（services.jenkins_* 未接凭证）"
  JOBS='{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"getJobs","arguments":{}}}'
  run mcp_roundtrip "" "jenkins-mcp" "$MCP_INIT" "$MCP_INITD" "$JOBS"
  JOBS_RESP=$(jsonrpc_pick "$output" 3)
  [ -n "$JOBS_RESP" ] || fail "无 id=3 响应（服务端未起/握手失败）"
  echo "$JOBS_RESP" | jq -e 'has("error") | not' >/dev/null || fail "JSON-RPC error 层失败"
  echo "$JOBS_RESP" | jq -e '.result.isError != true' >/dev/null || fail "getJobs isError=true（凭证或 URL 无效）"
  echo "$JOBS_RESP" | jq -e '.result.content[0].text | length > 0' >/dev/null || fail "getJobs 结果为空"
}

@test "⑫L3 gerrit 真实只读：get_most_recent_cl 返回真实变更数据" {
  req_container
  container_env_has GERRIT_URL || skip "容器 env 无 GERRIT_URL（services.gerrit_* 未接凭证）"
  # GERRIT_CONFIG_PATH 为 entrypoint 进程级导出（docker exec 新进程不继承）——显式传导
  GERRIT_USERNAME_ARG=$(docker exec "$CONTAINER" env | grep '^GERRIT_USERNAME=' | cut -d= -f2)
  # gerrit 1.0.8 需位置参数 stdio（缺省=streamable-http 服务形态，实测）；真实调用
  # 工具实名 get_most_recent_cl（1.0.8 无 list_projects——wheel 源码实证，拍板口径修正）
  CL='{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_most_recent_cl","arguments":{"user":"'"$GERRIT_USERNAME_ARG"'"}}}'
  run mcp_roundtrip "-e GERRIT_CONFIG_PATH=/home/mcp/gerrit-config.json" "/opt/gerrit-mcp/bin/gerrit-mcp-server stdio" "$MCP_INIT" "$MCP_INITD" "$CL"
  CL_RESP=$(jsonrpc_pick "$output" 3)
  [ -n "$CL_RESP" ] || fail "无 id=3 响应（镜像内 gerrit venv 需 CI 重建后复验）"
  echo "$CL_RESP" | jq -e 'has("error") | not' >/dev/null || fail "JSON-RPC error 层失败"
  echo "$CL_RESP" | jq -e '.result.isError != true' >/dev/null || fail "get_most_recent_cl isError=true（凭证/URL/网络待查）"
  echo "$CL_RESP" | jq -e '.result.content[0].text | length > 0' >/dev/null || fail "结果为空"
}

@test "⑬L3 atlassian 真实只读：confluence_search 返回真实空间数据" {
  req_container
  container_env_has CONFLUENCE_PERSONAL_TOKEN || skip "容器 env 无 CONFLUENCE_PERSONAL_TOKEN（services.atlassian 未接凭证）"
  # 0.25.1 实名修正：无 get_confluence_spaces（tools/list 实测 96 工具 confluence_*
  # 前缀体系）——只读空间列举等价=confluence_search query type=space
  SP='{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"confluence_search","arguments":{"query":"type=space","limit":3}}}'
  run mcp_roundtrip "" "/opt/atlassian-mcp/bin/mcp-atlassian" "$MCP_INIT" "$MCP_INITD" "$SP"
  SP_RESP=$(jsonrpc_pick "$output" 3)
  [ -n "$SP_RESP" ] || fail "无 id=3 响应（镜像内 atlassian venv 需 CI 重建后复验）"
  echo "$SP_RESP" | jq -e 'has("error") | not' >/dev/null || fail "JSON-RPC error 层失败"
  echo "$SP_RESP" | jq -e '.result.isError != true' >/dev/null || fail "confluence_search isError=true（凭证/URL/网络待查）"
  echo "$SP_RESP" | jq -e '.result.content[0].text | length > 0' >/dev/null || fail "结果为空"
}


# ── v3 单端口 HTTPS 路径路由（需求方 2026-12-28 确认）：https://<宿主>:8888/<station>/<user>/sse ──
# 前置=make up（渲染+TLS+ports 打开）；自签 curl -k 形态
HTTPS_BASE="${HTTPS_BASE:-https://127.0.0.1:8888}"

@test "⑭HTTPS 路径路由 github：/github/default/sse tools/list=48（curl -k 自签）" {
  req_container
  run sh "$BATS_TEST_DIRNAME/sse-call.sh" "$HTTPS_BASE/github/default" tools/list
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.tools | length == 48' >/dev/null || fail "工具数≠48: $(echo "$output" | head -c 200)"
}

@test "⑮HTTPS 路径路由 gerrit：/gerrit/<user>/sse tools/list + L3 真实变更" {
  req_container
  USER_ARG=$(docker exec "$CONTAINER" env | grep '^GERRIT_USERNAME=' | cut -d= -f2)
  run sh "$BATS_TEST_DIRNAME/sse-call.sh" "$HTTPS_BASE/gerrit/$USER_ARG" tools/list
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.tools | length >= 1' >/dev/null || fail "tools/list 空: $(echo "$output" | head -c 200)"
  run sh "$BATS_TEST_DIRNAME/sse-call.sh" "$HTTPS_BASE/gerrit/$USER_ARG" get_most_recent_cl "{\"user\":\"$USER_ARG\"}"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.isError != true' >/dev/null || fail "L3 isError=true: $(echo "$output" | head -c 200)"
}

@test "⑯HTTPS 路径路由 atlassian：/atlassian/<user>/sse tools/list（token 占位 skip）" {
  req_container
  if [ "$(docker exec "$CONTAINER" env | grep '^CONFLUENCE_PERSONAL_TOKEN=' | cut -d= -f2)" = '<TOKEN>' ]; then
    skip "CONFLUENCE_PERSONAL_TOKEN 仍为占位（需求方填有效 PAT 后此用例即绿）"
  fi
  USER_ARG=$(docker exec "$CONTAINER" env | grep '^CONFLUENCE_PERSONAL_TOKEN=' >/dev/null && docker exec "$CONTAINER" sh -c 'grep -o "\"user\": \"[^\"]*\"" /etc/mcp-gw/render/env/*.sh 2>/dev/null | head -1 | cut -d\" -f4')
  run sh "$BATS_TEST_DIRNAME/sse-call.sh" "$HTTPS_BASE/atlassian/${USER_ARG:-alice}" tools/list
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.tools | length >= 1' >/dev/null || fail "tools/list 空: $(echo "$output" | head -c 200)"
}

@test "⑰HTTPS 路径路由 jenkins：/jenkins/<user>/sse tools/list + L3 真实任务" {
  req_container
  USER_ARG=$(docker exec "$CONTAINER" env | grep '^JENKINS_USER=' | cut -d= -f2)
  run sh "$BATS_TEST_DIRNAME/sse-call.sh" "$HTTPS_BASE/jenkins/$USER_ARG" tools/list
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.tools | length >= 1' >/dev/null || fail "tools/list 空: $(echo "$output" | head -c 200)"
  run sh "$BATS_TEST_DIRNAME/sse-call.sh" "$HTTPS_BASE/jenkins/$USER_ARG" getJobs '{}'
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.isError != true' >/dev/null || fail "L3 isError=true: $(echo "$output" | head -c 200)"
}

@test "⑱多用户多实例并存：services 矩阵渲染实例数=路由数（渲染级断言）" {
  run python3 deploy/render-stack.sh mcp-gw.sample.yaml /tmp/mcp-gw-render-check
  [ "$status" -eq 0 ]
  N=$(grep -c 'handle_path' /tmp/mcp-gw-render-check/Caddyfile)
  M=$(grep -c '\[program:sg-' /tmp/mcp-gw-render-check/supervisord.conf)
  [ "$N" -ge 4 ] || fail "路由数 $N <4（四站基线）"
  [ "$M" = "$N" ] || fail "实例数($M)≠路由数($N)"
  rm -rf /tmp/mcp-gw-render-check
}
