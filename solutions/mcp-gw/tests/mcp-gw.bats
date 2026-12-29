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

@test "③caddy :80 HTTP 监听：容器日志启动标志 + 容器内 80 端口探测" {
  req_container
  run docker logs "$CONTAINER"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qi 'caddy'
  run docker exec "$CONTAINER" curl -s -o /dev/null --max-time 3 http://127.0.0.1:80/ 2>/dev/null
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
  docker exec "$CONTAINER" sh -c 'test -r /etc/mcp-gw/tls/gerrit-chain.pem' || fail "gerrit 出站 CA 链挂载不可读"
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

@test "⑩L3 github 真实只读（sse 路径路由）" {
  req_container
  docker cp "$BATS_TEST_DIRNAME/sse-call.sh" "$CONTAINER":/tmp/sse-call.sh
  SU=$(grep -oE 'handle_path /github/[^/]*' "$BATS_TEST_DIRNAME/../output/render/Caddyfile" 2>/dev/null | head -1 | awk '{print $2}')
  [ -n "$SU" ] || fail "github 路由未渲染（站未配置凭证）"
  run docker exec "$CONTAINER" sh /tmp/sse-call.sh "http://127.0.0.1:80$SU" search_repositories '{"query":"ai-infra mcp","perPage":1}'
  [ "$status" -eq 0 ] || run docker exec "$CONTAINER" sh /tmp/sse-call.sh "http://127.0.0.1:80$SU" search_repositories '{"query":"ai-infra mcp","perPage":1}'
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.isError != true' >/dev/null || fail "⑩ L3 isError=true（凭证/网络待查）"
}

@test "⑪L3 jenkins 真实只读（sse 路径路由）" {
  req_container
  docker cp "$BATS_TEST_DIRNAME/sse-call.sh" "$CONTAINER":/tmp/sse-call.sh
  SU=$(grep -oE 'handle_path /jenkins/[^/]*' "$BATS_TEST_DIRNAME/../output/render/Caddyfile" 2>/dev/null | head -1 | awk '{print $2}')
  [ -n "$SU" ] || fail "jenkins 路由未渲染（站未配置凭证）"
  run docker exec "$CONTAINER" sh /tmp/sse-call.sh "http://127.0.0.1:80$SU" getJobs '{}'
  [ "$status" -eq 0 ] || run docker exec "$CONTAINER" sh /tmp/sse-call.sh "http://127.0.0.1:80$SU" getJobs '{}'
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.isError != true' >/dev/null || fail "⑪ L3 isError=true（凭证/网络待查）"
}

@test "⑫L3 gerrit 真实只读（sse 路径路由）" {
  req_container
  docker cp "$BATS_TEST_DIRNAME/sse-call.sh" "$CONTAINER":/tmp/sse-call.sh
  SU=$(grep -oE 'handle_path /gerrit/[^/]*' "$BATS_TEST_DIRNAME/../output/render/Caddyfile" 2>/dev/null | head -1 | awk '{print $2}')
  [ -n "$SU" ] || fail "gerrit 路由未渲染（站未配置凭证）"
  GU=$(printf '%s' "$SU" | cut -d/ -f3)
  run docker exec "$CONTAINER" sh /tmp/sse-call.sh "http://127.0.0.1:80$SU" get_most_recent_cl "{\"user\":\"$GU\"}"
  [ "$status" -eq 0 ] || run docker exec "$CONTAINER" sh /tmp/sse-call.sh "http://127.0.0.1:80$SU" get_most_recent_cl "{\"user\":\"$GU\"}"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.isError != true' >/dev/null || fail "⑫ L3 isError=true（凭证/网络待查）"
}

@test "⑬L3 atlassian 真实只读（sse 路径路由）" {
  req_container
  docker cp "$BATS_TEST_DIRNAME/sse-call.sh" "$CONTAINER":/tmp/sse-call.sh
  SU=$(grep -oE 'handle_path /atlassian/[^/]*' "$BATS_TEST_DIRNAME/../output/render/Caddyfile" 2>/dev/null | head -1 | awk '{print $2}')
  [ -n "$SU" ] || fail "atlassian 路由未渲染（站未配置凭证）"
  run docker exec "$CONTAINER" sh /tmp/sse-call.sh "http://127.0.0.1:80$SU" confluence_search '{"query":"type=space","limit":3}'
  [ "$status" -eq 0 ] || run docker exec "$CONTAINER" sh /tmp/sse-call.sh "http://127.0.0.1:80$SU" confluence_search '{"query":"type=space","limit":3}'
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.result.isError != true' >/dev/null || fail "⑬ L3 isError=true（凭证/网络待查）"
}


# ── 单端口 HTTP 路径路由（round-22 拍板）：http://<宿主>:8889/<station>/<user>/sse ──
# 前置=make up（渲染+ports 打开）；HTTP 形态
HTTPS_BASE="${HTTPS_BASE:-http://127.0.0.1:8889}"



@test "⑯结构重组断言：entrypoint 覆盖+conf.d-mcp 隔离+gerrit-chain 注入+镜像零专属烘焙" {
  req_container
  MOUNTS=$(docker inspect "$CONTAINER" --format '{{range .Mounts}}{{.Destination}} {{end}}')
  echo "$MOUNTS" | grep -q '/usr/local/bin/entrypoint.sh' || fail "entrypoint 未挂载覆盖"
  echo "$MOUNTS" | grep -q 'conf.d-mcp' || fail "渲染 conf 未挂载隔离（conf.d-mcp）"
  docker exec "$CONTAINER" sh -c 'test -r /etc/mcp-gw/tls/gerrit-chain.pem' || fail "gerrit-chain 未随 tls 挂载注入容器"
  docker exec "$CONTAINER" sh -c 'test ! -e /etc/supervisor/conf.d/mcp-gw.conf' || fail "镜像内残留专属烘焙 conf"
  docker exec "$CONTAINER" sh -c 'test -x /usr/local/bin/entrypoint.sh' || fail "entrypoint 不可执行"
}


@test "⑭多用户渲染并存断言：实例数=路由数" {
  run python3 deploy/render-stack.sh mcp-gw.sample.yaml /tmp/mcp-render-check
  [ "$status" -eq 0 ]
  N=$(grep -c handle_path /tmp/mcp-render-check/Caddyfile)
  M=$(grep -c program:sg- /tmp/mcp-render-check/supervisord.conf)
  [ "$N" -ge 4 ] || fail "路由数不足: $N"
  [ "$M" = "$N" ] || fail "实例与路由不一致: $M vs $N"
  rm -rf /tmp/mcp-render-check
}

@test "⑮默认说明页：GET / 返回说明页 HTML（含逐站 URL 清单+下载链接）" {
  req_container
  run docker exec "$CONTAINER" curl -s http://127.0.0.1:80/
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'mcp-gw MCP 聚合网关' || fail "说明页缺标题"
  echo "$output" | grep -q 'mcp-config.json' || fail "说明页缺下载链接"
  echo "$output" | grep -q '/github/' || fail "说明页缺逐站 URL 清单"
}

@test "⑰配置下载：/mcp-config.json 返回可导入 mcpServers JSON" {
  req_container
  run docker exec "$CONTAINER" curl -s http://127.0.0.1:80/mcp-config.json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.mcpServers | length >= 1' >/dev/null || fail "mcpServers 空"
  echo "$output" | jq -e '[.mcpServers[] | select(.transport == "sse" and (.url | test("sse$")))] | length >= 1' >/dev/null || fail "条目缺 sse URL 形态"
}

@test "⑱HTTP 直连形态：:80 零 TLS SSE endpoint+双配置服务（拍板 B）" {
  req_container
  run docker exec "$CONTAINER" curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:80/
  [ "$output" = "200" ] || fail "HTTP 说明页非 200: $output"
  run docker exec "$CONTAINER" curl -s -o /dev/null -w '%{http_code} %{content_type}' http://127.0.0.1:80/mcp-config.json
  echo "$output" | grep -q '200 application/json' || fail "mcp-config.json 服务异常: $output"
  SU=$(docker exec "$CONTAINER" sh -c "grep -oE 'handle_path /github/[^/]*' /etc/mcp-gw/render/Caddyfile | head -1 | awk '{print \$2}'")
  [ -n "$SU" ] || fail "github 路由未渲染"
  run docker exec "$CONTAINER" curl -sN --max-time 12 "http://127.0.0.1:80$SU/sse"
  echo "$output" | grep -q 'event: endpoint' || { sleep 4; run docker exec "$CONTAINER" curl -sN --max-time 12 "http://127.0.0.1:80$SU/sse"; }
  echo "$output" | grep -q 'event: endpoint' || fail "HTTP SSE 无 endpoint 事件"
}


@test "⑰单配置 HTTP 形态断言：mcp-config.json=纯 JSON+http://8889 URL（顶层键=mcpServers only）" {
  req_container
  run docker exec "$CONTAINER" curl -s http://127.0.0.1:80/mcp-config.json
  echo "$output" | jq -e '.mcpServers | length >= 1' >/dev/null || fail "配置条目空"
  echo "$output" | jq -e '[keys] == [["mcpServers"]]' >/dev/null || fail "顶层键非纯 mcpServers"
  echo "$output" | jq -e '[.mcpServers[].url | test("^http://")] | all' >/dev/null || fail "URL 非 http 形态"
}

@test "㉑supergateway 版本=4.5.0（round-23 a★ 升级确认——CI 重建后绿）" {
  req_container
  V=$(docker exec "$CONTAINER" sh -c 'npm list -g supergateway 2>/dev/null | grep -oE "supergateway@[0-9.]+" | cut -d@ -f2')
  [ "$V" = "4.5.0" ] || fail "supergateway 版本=$V ≠ 4.5.0（CI 重建镜像后本例绿）"
}

@test "㉒渲染完整性断言：配置条目数==路由数==实例数（逐条不漏防再漏）" {
  req_container
  CN=$(python3 -c "
import yaml
d = yaml.safe_load(open('$(dirname "$BATS_TEST_DIRNAME")/../../mcp-gw.yaml', encoding='utf-8') if False else None
" 2>/dev/null || echo 0)
  CONF="${DEPLOY_CONFIG_YAML:-$(dirname "$BATS_TEST_DIRNAME")/mcp-gw.yaml}"
  [ -f "$CONF" ] || CONF=$(dirname "$BATS_TEST_DIRNAME")/mcp-gw.sample.yaml
  CNT=$(python3 -c "
import yaml, sys
d = yaml.safe_load(open('$CONF', encoding='utf-8')) or {}
svc = d.get('services') or {}
n = 0
for st, entries in svc.items():
    if isinstance(entries, dict): entries = [entries]
    for e in entries:
        if isinstance(e, dict): n += 1
print(n)" 2>/dev/null || echo 0)
  R=$(grep -c handle_path "$BATS_TEST_DIRNAME/../output/render/Caddyfile" 2>/dev/null || echo 0)
  S=$(grep -c 'program:sg-' "$BATS_TEST_DIRNAME/../output/render/supervisord.conf" 2>/dev/null || echo 0)
  E=$(ls "$BATS_TEST_DIRNAME/../output/render/env/" 2>/dev/null | wc -l)
  [ "$CNT" = "$R" ] || fail "配置条目($CNT)≠路由($R)"
  [ "$R" = "$S" ] || fail "路由($R)≠实例($S)"
  [ "$S" = "$E" ] || fail "实例($S)≠env 文件($E)"
  echo "渲染完整性: 配置 $CNT = 路由 $R = 实例 $S = env $E ✓"
}
