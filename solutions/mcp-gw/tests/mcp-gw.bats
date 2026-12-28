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
# ② 预期值=部署注入的 PUID（config-driven；缺省=宿主 id -u）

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

@test "②UID/GID 归一：容器运行用户=部署 PUID/PGID 配置值" {
  req_container
  EXPECT=$(docker inspect "$CONTAINER" --format '{{range .Config.Env}}{{if eq (printf "%.5s" .) "PUID="}}{{printf "%s" .}}{{end}}{{end}}' | cut -d= -f2)
  EXPECTG=$(docker inspect "$CONTAINER" --format '{{range .Config.Env}}{{if eq (printf "%.5s" .) "PGID="}}{{printf "%s" .}}{{end}}{{end}}' | cut -d= -f2)
  [ -n "$EXPECT" ] || { EXPECT=$(id -u); EXPECTG=$(id -g); }
  GOT=$(docker exec "$CONTAINER" id -u mcp 2>/dev/null)
  GOTG=$(docker exec "$CONTAINER" id -g mcp 2>/dev/null)
  [ "$GOT" = "$EXPECT" ] || fail "mcp uid=$GOT ≠ 部署 PUID=$EXPECT"
  [ "$GOTG" = "$EXPECTG" ] || fail "mcp gid=$GOTG ≠ 部署 PGID=$EXPECTG"
}

@test "③caddy 443 TLS 监听：容器日志启动标志 + 容器内 443 端口探测（v3）" {
  req_container
  run docker logs "$CONTAINER"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qi 'caddy'
  run docker exec "$CONTAINER" curl -sk -o /dev/null --max-time 3 https://127.0.0.1:443/ 2>/dev/null
  [ "$status" -eq 0 ]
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

@test "⑧挂载与 TLS 权限（v3 对齐）：渲染/证书挂载只读可读+TLS key 容器用户可读" {
  req_container
  docker exec "$CONTAINER" sh -c 'test -r /etc/mcp-gw/render/supervisord.conf' || fail "渲染产物挂载不可读"
  docker exec "$CONTAINER" sh -c 'test -r /etc/mcp-gw/render/Caddyfile' || fail "Caddyfile 挂载不可读"
  docker exec "$CONTAINER" sh -c 'test -r /etc/mcp-gw/tls/mcp-gw.crt' || fail "TLS 证书挂载不可读"
  docker exec "$CONTAINER" sh -c 'test -r /etc/mcp-gw/tls/mcp-gw.key' || fail "TLS key 挂载不可读（归一用户读取依赖——见 tls-certgen 0644）"
}

@test "⑨服务凭证接线核验（v3）：渲染实例 env 在位+键配置驱动" {
  req_container
  run docker exec "$CONTAINER" sh -c 'ls /etc/mcp-gw/render/env/*.sh 2>/dev/null | wc -l'
  [ "$status" -eq 0 ]
  [ "${output:-0}" -ge 1 ] || fail "render 实例 env 文件为空（渲染接线断）"
  run docker exec "$CONTAINER" sh -c 'cat /etc/mcp-gw/render/env/*.sh 2>/dev/null'
  [ "$status" -eq 0 ]
  if echo "$output" | grep -q '^GITHUB_PERSONAL_ACCESS_TOKEN='; then
    echo "$output" | grep -q '^GITHUB_MCP_TOKEN=' || fail "github 双键注入断链（官方键有而别名无）"
  fi
  if echo "$output" | grep -qE '^GITHUB_PERSONAL_ACCESS_TOKEN=.+'; then
    echo "$output" | grep -q '^GITHUB_MCP_TOKEN=' || fail "github 双键注入断链（官方键有值而别名无）"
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

@test "⑭SSE 动态 tools/list：渲染路由全量遍历（配置驱动零硬编码）" {
  req_container
  docker cp "$BATS_TEST_DIRNAME/sse-call.sh" "$CONTAINER":/tmp/sse-call.sh
  ROUTES=$(docker exec "$CONTAINER" grep -oE 'handle_path [^ ]+' /etc/mcp-gw/render/Caddyfile | sed 's|handle_path ||')
  [ -n "$ROUTES" ] || fail "渲染路由空"
  N=0
  for r in $ROUTES; do
    R=$(sh /tmp/sse-call.sh "https://127.0.0.1:443$r" tools/list 2>/dev/null | grep '"id":2' | head -1)
    T=$(printf '%s' "$R" | jq -r '.result.tools | length' 2>/dev/null || echo 0)
    [ "${T:-0}" -ge 1 ] || fail "路由 $r tools/list 空: $(printf '%s' "$R" | head -c 120)"
    N=$((N + 1))
  done
  [ "$N" -ge 4 ] || fail "渲染路由 $N <4（四站基线）"
}

@test "⑮L3 真实调用动态遍历：按站分发工具（凭证在位站=真实数据）" {
  req_container
  ROUTES=$(grep -oE 'handle_path [^ ]+' "$(dirname "$BATS_TEST_DIRNAME")/../output/render/Caddyfile" 2>/dev/null | sed 's|handle_path ||')
  [ -n "$ROUTES" ] || fail "渲染路由空（先 make up）"
  N=0; FAILS=""
  for r in $ROUTES; do
    ST=$(printf '%s' "$r" | cut -d/ -f2)
    U=$(printf '%s' "$r" | cut -d/ -f3)
    case $ST in
      github)    TOOL=search_repositories; ARGS='{"query":"ai-infra mcp","perPage":1}' ;;
      jenkins)   TOOL=getJobs; ARGS='{}' ;;
      gerrit)    TOOL=get_most_recent_cl; ARGS="{\"user\":\"$U\"}" ;;
      atlassian) TOOL=confluence_search; ARGS='{"query":"type=space","limit":3}' ;;
      *) continue ;;
    esac
    R=$(sh "$(dirname "$BATS_TEST_DIRNAME")/sse-call.sh" "https://127.0.0.1:443/$ST/$U" "$TOOL" "$ARGS" 2>/dev/null | grep '"id":2' | head -1)

    if printf '%s' "$R" | jq -e '.result.isError != true' >/dev/null 2>&1; then
      N=$((N + 1))
    else
      FAILS="$FAILS $ST"
    fi
  done
  [ -z "$FAILS" ] || fail "真实调用失败站:$FAILS（token 占位/未接凭证站=预期红，需求方填值后绿）"
}

@test "⑯结构重组断言：entrypoint 覆盖+conf.d-mcp 隔离+gerrit-chain 注入+镜像零专属烘焙" {
  req_container
  MOUNTS=$(docker inspect "$CONTAINER" --format '{{range .Mounts}}{{.Destination}} {{end}}')
  echo "$MOUNTS" | grep -q '/usr/local/bin/entrypoint.sh' || fail "entrypoint 未挂载覆盖"
  echo "$MOUNTS" | grep -q 'conf.d-mcp' || fail "渲染 conf 未挂载隔离（conf.d-mcp）"
  echo "$MOUNTS" | grep -q 'gerrit-chain.pem' || fail "gerrit-chain 未挂载注入"
  docker exec "$CONTAINER" sh -c 'test ! -e /etc/supervisor/conf.d/mcp-gw.conf' || fail "镜像内残留专属烘焙 conf"
  docker exec "$CONTAINER" sh -c 'test -x /usr/local/bin/entrypoint.sh' || fail "entrypoint 不可执行"
}

@test "⑰HTTPS jenkins：/jenkins/alice/sse tools/list + getJobs" {
  req_container
  run docker exec mcp-gw sh /tmp/sse-call.sh "https://127.0.0.1:443/jenkins/alice" tools/list
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.tools | length >= 1' >/dev/null
  run docker exec mcp-gw sh /tmp/sse-call.sh "https://127.0.0.1:443/jenkins/alice" getJobs "{}"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.isError != true' >/dev/null
}

@test "⑱多用户渲染并存断言：实例数=路由数" {
  run python3 deploy/render-stack.sh mcp-gw.sample.yaml /tmp/mcp-render-check
  [ "$status" -eq 0 ]
  N=$(grep -c handle_path /tmp/mcp-render-check/Caddyfile)
  M=$(grep -c program:sg- /tmp/mcp-render-check/supervisord.conf)
  [ "$N" -ge 4 ] || fail "路由数不足: $N"
  [ "$M" = "$N" ] || fail "实例与路由不一致: $M vs $N"
  rm -rf /tmp/mcp-render-check
}

@test "⑲默认说明页：GET / 返回说明页 HTML（含逐站 URL 清单+下载链接）" {
  req_container
  run docker exec "$CONTAINER" curl -sk https://127.0.0.1:443/
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'mcp-gw MCP 聚合网关' || fail "说明页缺标题"
  echo "$output" | grep -q 'mcp-config.json' || fail "说明页缺下载链接"
  echo "$output" | grep -q '/github/' || fail "说明页缺逐站 URL 清单"
}

@test "⑳配置下载：/mcp-config.json 返回可导入 mcpServers JSON" {
  req_container
  run docker exec "$CONTAINER" curl -sk https://127.0.0.1:443/mcp-config.json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.mcpServers | length >= 1' >/dev/null || fail "mcpServers 空"
  echo "$output" | jq -e '[.mcpServers[] | select(.transport == "sse" and (.url | test("sse$")))] | length >= 1' >/dev/null || fail "条目缺 sse URL 形态"
}
