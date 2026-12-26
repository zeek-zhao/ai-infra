# features/steps/mcp.bash —— mcp-gw 步骤（运行时场景前置=make up 已部署；本地只拉不编）
#
# 结构级场景：真实驱动 solutions/mcp-gw/Makefile 胶水目标（answers/render-input/config）
# + common/render 引擎，断言映射渲染全链。
# 运行时级场景：断言已部署容器（make up 产物）；镜像相关断言（UID/data/atlassian 等）
# 在 CI 重建镜像前为红——红因与交付报告逐一对应。

MCP_TMP=""
MCP_CONTAINER="${MCP_CONTAINER:-mcp-gw}"
MCP_SOL_DIR="$CORE_ROOT/solutions/mcp-gw"
MCP_LAST_JSON=""

mcp_setup() {
  MCP_TMP=$(mktemp -d /tmp/mcp-bdd.XXXXXX)
  mkdir -p "$MCP_TMP/deploy-root"
}

mcp_teardown() {
  [ -n "$MCP_TMP" ] && rm -rf "$MCP_TMP"
  return 0
}

# mcp_rpc <env参数串> <容器内命令串> <请求行...> —— MCP stdio JSON-RPC 往返（响应行集合）
# 注意：bats 测试体 set -e——管道尾命令非零须 || true 兜底（握手失败=响应空集，
# 由 Then 断言判定，不在 When 步骤中断）
mcp_rpc() {
  local env_args="$1"; shift
  local cmd_args="$1"; shift
  local req
  {
    for req in "$@"; do printf '%s\n' "$req"; done
    sleep "${MCP_WAIT:-8}"
  } | docker exec -i $env_args "$MCP_CONTAINER" $cmd_args 2>/dev/null || true
}

# ── Given ─────────────────────────────────────────────────────────
step_given_mcp_配置样例已就绪() {
  cp "$MCP_SOL_DIR/mcp-gw.sample.yaml" "$MCP_TMP/mcp-gw.yaml"
  test -s "$MCP_TMP/mcp-gw.yaml"
}

step_given_mcp_容器已部署() {
  docker inspect "$MCP_CONTAINER" --format '{{.State.Running}}' 2>/dev/null | grep -q true \
    || fail "容器 $MCP_CONTAINER 未运行（前置：cd solutions/mcp-gw && make up；CI 重建镜像后复验）"
}

# ── When ──────────────────────────────────────────────────────────
step_when_执行配置映射渲染() {
  # 真实驱动 Makefile 胶水（answers 目标=渲染输入补全+映射+answers 合成全链）
  cd "$MCP_SOL_DIR"
  run make answers CONFIG_YAML="$MCP_TMP/mcp-gw.yaml" DEPLOY_ROOT="$MCP_TMP/deploy-root"
  cd - >/dev/null
}

step_when_执行_make_config() {
  cd "$MCP_SOL_DIR"
  run make config CONFIG_YAML="$MCP_TMP/config-copy.yaml"
  cd - >/dev/null
}

step_when_mcp_握手() {
  # mcp 握手 github-mcp | gerrit-mcp | atlassian-mcp | jenkins-mcp
  local INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"bdd-probe","version":"0.1.0"}}}'
  local INITD='{"jsonrpc":"2.0","method":"notifications/initialized"}'
  local LIST='{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
  local env_args="" cmd_args=""
  case $1 in
    github-mcp)    cmd_args="github-mcp-server stdio" ;;
    gerrit-mcp)    cmd_args="/opt/gerrit-mcp/bin/gerrit-mcp-server" ;;
    atlassian-mcp) cmd_args="/opt/atlassian-mcp/bin/mcp-atlassian" ;;
    jenkins-mcp)
      env_args="-e JENKINS_URL=https://jenkins.example.com -e JENKINS_USERNAME=bdd-probe -e JENKINS_API_TOKEN=bdd-handshake-only"
      cmd_args="jenkins-mcp" ;;
    *) fail "未知 mcp 站: $1" ;;
  esac
  MCP_LAST_JSON=$(mcp_rpc "$env_args" "$cmd_args" "$INIT" "$INITD" "$LIST")
  # 响应落盘（github tools/list 响应可达数十 KB——经 argv 传参会 E2BIG，文件传递）
  printf '%s\n' "$MCP_LAST_JSON" > "$MCP_TMP/handshake.out"
  # 退出码语义=id:1 响应在场（Then 退出码为 0 消费 $status）
  run grep -q '"id":1' "$MCP_TMP/handshake.out"
}

# ── Then/And ──────────────────────────────────────────────────────
step_then_退出码为_0() {
  [ "${LAST_STATUS:-$status}" -eq 0 ] || fail "退出码=${LAST_STATUS:-$status}（输出: ${LAST_OUTPUT:-$output}）"
}

step_then_answers_含宿主_PUID_与容器端口() {
  local cfg="$MCP_TMP/deploy-root/mcp-gw/config.yaml"
  test -s "$cfg" || fail "answers 未生成: $cfg"
  grep -qE "^PUID=$(id -u)$" "$cfg" || fail "PUID 非宿主值（期望 $(id -u)）"
  grep -qE "^PGID=$(id -g)$" "$cfg" || fail "PGID 非宿主值（期望 $(id -g)）"
  grep -qE "^PORT=8888$" "$cfg" || fail "PORT 未取 container_port"
  grep -qE "^SOLUTION=mcp-gw$" "$cfg" || fail "SOLUTION 权威值缺失"
}

step_then_渲染声明无未填充占位符() {
  local decl="$MCP_TMP/declaration.env"
  CORE_STATE_DIR="$MCP_TMP/state" /bin/sh "$CORE_ROOT/common/render/cli.sh" rnd_render \
    "$CORE_ROOT/solutions/mcp-gw/deploy/declaration.tpl" \
    "$MCP_TMP/deploy-root/mcp-gw/config.yaml" "$decl" >/dev/null 2>&1 \
    || fail "rnd_render 失败"
  ! grep -q '{{' "$decl" || fail "声明存在未填充占位符: $(grep -m2 '{{' "$decl")"
}

step_then_配置副本与_sample_一致() {
  cmp -s "$MCP_TMP/config-copy.yaml" "$MCP_SOL_DIR/mcp-gw.sample.yaml" \
    || fail "make config 副本与 sample 不一致"
}

step_then_容器运行中() {
  docker ps --filter "name=$MCP_CONTAINER" --format '{{.Status}}' | grep -q '^Up' \
    || fail "docker ps 未显示 $MCP_CONTAINER Up"
}

step_then_容器运行用户_uid_与宿主一致() {
  [ "$(docker exec "$MCP_CONTAINER" id -u mcp 2>/dev/null)" = "$(id -u)" ] \
    || fail "容器 mcp 用户 uid ≠ 宿主 $(id -u)（CI 重建镜像后复验）"
}

step_then_容器运行用户_gid_与宿主一致() {
  [ "$(docker exec "$MCP_CONTAINER" id -g mcp 2>/dev/null)" = "$(id -g)" ] \
    || fail "容器 mcp 用户 gid ≠ 宿主 $(id -g)（CI 重建镜像后复验）"
}

step_then_容器日志含_supergateway_启动标志() {
  docker logs "$MCP_CONTAINER" 2>&1 | grep -qi supergateway || fail "日志无 supergateway 标志"
}

step_then_容器内_mcp_端口可连通() {
  docker exec "$MCP_CONTAINER" bash -c '(exec 3<>/dev/tcp/127.0.0.1/8888) 2>/dev/null' \
    || fail "容器内 8888 不可连通"
}

step_then_握手响应含_serverInfo() {
  grep '"id":1' "$MCP_TMP/handshake.out" | jq -e '.result.serverInfo.name | type == "string"' >/dev/null \
    || fail "initialize 响应无 serverInfo（响应头: $(head -c 200 "$MCP_TMP/handshake.out")）"
}

step_then_只读检索返回_JSON-RPC() {
  local SEARCH='{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"search_repositories","arguments":{"query":"ai-infra mcp","perPage":1}}}'
  local resp
  resp=$(mcp_rpc "" "github-mcp-server stdio" \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"bdd-probe","version":"0.1.0"}}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' "$SEARCH" | grep '"id":3' | tail -1)
  [ -n "$resp" ] || fail "无 id=3 响应"
  printf '%s\n' "$resp" | jq -e 'has("error") | not' >/dev/null || fail "JSON-RPC error: $resp"
  if printf '%s\n' "$resp" | jq -r '.result.content[0].text // ""' | grep -q 'login/device'; then
    skip "github 未配 GITHUB_MCP_TOKEN：返回授权引导而非检索数据（协议链路已验证）"
  fi
  printf '%s\n' "$resp" | jq -e '.result.content[0].text | length > 0' >/dev/null || fail "检索结果为空"
}

step_then_容器用户可写可删_data() {
  docker exec -u "$(id -u):$(id -g)" "$MCP_CONTAINER" touch /data/.bdd-perm-probe \
    && docker exec -u "$(id -u):$(id -g)" "$MCP_CONTAINER" rm /data/.bdd-perm-probe \
    || fail "容器用户（宿主 uid/gid）对 /data touch+rm 失败（CI 重建镜像后复验）"
}
