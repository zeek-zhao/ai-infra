#!/usr/bin/env bats
# caddy-check 断言（下沉测试）——caddy-render.py 夹具渲染：三门站点/NET 注入/反代段/条件产物降级
SCRIPTS_DIR="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)/scripts"
FIX="$BATS_TEST_DIRNAME/fixtures"

setup() {
  TMP="$(mktemp -d)"
  mkdir -p "$TMP/app/discover" "$TMP/app/caddy" "$TMP/app/net-page"
  cp "$FIX/registry.json" "$TMP/app/discover/registry.json"
}
teardown() { rm -rf "$TMP"; }

render() { # render <caddy_sites_json> <net_page> [net_data_dir] [mode] [health_report] [tmpl]
  NET_DATA_DIR="${3:-$FIX/net-data}" APP_DATA_DIR="$TMP/app" NET_MODE="${4:-shared}" \
  LAN_PORT=8000 DISCOVER_NETWORKS="ai-infra-net" CADDY_SITES="$1" NET_PAGE="$2" \
  HEALTH_REPORT="${5:-true}" \
  HOST_LAN_IPS="10.22.67.214" CADDY_TMPL="${6:-}" \
  CADDY_TEMPLATES_DIR="$(dirname "$SCRIPTS_DIR")/templates/caddy" \
  python3 "$SCRIPTS_DIR/render/caddy-render.py"
}

@test "caddy-render: 三门站点+NET 页面注入+反代段（夹具渲染零报错）" {
  run render '[]' true
  [ "$status" -eq 0 ]
  grep -q 'admin localhost:2019' "$TMP/app/caddy/Caddyfile"
  grep -q 'https://gateway.test.ts.net:443' "$TMP/app/caddy/Caddyfile"
  grep -q 'https://10.126.126.11:443' "$TMP/app/caddy/Caddyfile"
  grep -q 'https://:8000' "$TMP/app/caddy/Caddyfile"
  grep -q 'handle_path /net/\*' "$TMP/app/caddy/sites.caddy"
  grep -q '# BEGIN ai-infra-discover' "$TMP/app/caddy/discover.caddy"
  grep -q 'reverse_proxy 172.19.0.5:80' "$TMP/app/caddy/discover.caddy"
  grep -q 'reverse_proxy 10.22.67.214:80' "$TMP/app/caddy/discover.caddy"
}

@test "caddy-render: certs-ts 条件产物降级（缺失→TS 门用门证书+如实标注）" {
  cp -r "$FIX/net-data" "$TMP/net2"
  rm -rf "$TMP/net2/certs-ts"
  run render '[]' true "$TMP/net2"
  [ "$status" -eq 0 ]
  [[ "$output" == *"certs-ts 缺失——降级门证书"* ]]
  grep -q 'https://gateway.test.ts.net:443' "$TMP/app/caddy/Caddyfile"
}

@test "caddy-render: NET_PAGE=false 零注入+路径条目容器名解析" {
  run render '[{"name":"devbox","path":"/devbox/*","upstream":"devbox-a:9000"}]' false
  [ "$status" -eq 0 ]
  grep -q 'reverse_proxy 172.19.0.5:9000' "$TMP/app/caddy/sites.caddy"
  if grep -q 'handle_path /net/\*' "$TMP/app/caddy/sites.caddy"; then
    flunk "NET_PAGE=false 仍注入 /net/* 直出段"
  fi
}

@test "caddy-render: host 站点条目注入 HOST_SITES 段" {
  run render '[{"name":"home","match":"host","host":"home.gateway.lan","upstream":"host:8080","tls":"gate"}]' true
  [ "$status" -eq 0 ]
  grep -q 'https://home.gateway.lan:443' "$TMP/app/caddy/Caddyfile"
  grep -q 'reverse_proxy 10.22.67.214:8080' "$TMP/app/caddy/Caddyfile"
}

@test "caddy-render: 白名单形态（host——零 :80/零通配/接口 IP 绑定/disable_redirects）+shared 通配维持（零 LAN——bridge netns 内）" {
  run render '[]' true "$FIX/net-data" host
  [ "$status" -eq 0 ]
  if grep -q 'http://:80' "$TMP/app/caddy/Caddyfile"; then flunk "host 形态含 :80——零 LAN 违约束"; fi
  if grep -q 'https://:443' "$TMP/app/caddy/Caddyfile"; then flunk "host 形态含通配 :443——LAN 可达违约束"; fi
  grep -q 'auto_https disable_redirects' "$TMP/app/caddy/Caddyfile"
  grep -qE 'https://[0-9.]+:443 \{' "$TMP/app/caddy/Caddyfile"
  grep -q 'https://127.0.0.1:443 {' "$TMP/app/caddy/Caddyfile"
  run render '[]' true "$FIX/net-data" shared
  [ "$status" -eq 0 ]
  grep -q 'https://:443 {' "$TMP/app/caddy/Caddyfile"
}

@test "caddy-render: NET 页面注入含裸 /net 301（浏览器无尾斜杠口径）" {
  run render '[]' true
  [ "$status" -eq 0 ]
  grep -q '@net_no_slash path /net' "$TMP/app/caddy/sites.caddy"
  grep -q 'redir @net_no_slash /net/ 301' "$TMP/app/caddy/sites.caddy"
  grep -q 'handle_path /net/\*' "$TMP/app/caddy/sites.caddy"
}

@test "caddy-render: 名录端口缺省 upstream=首 internal TCP 端口+published 候选注释" {
  cp "$FIX/registry-ports.json" "$TMP/app/discover/registry.json"
  run render '[]' true
  [ "$status" -eq 0 ]
  grep -q 'reverse_proxy 172.19.0.9:7681' "$TMP/app/caddy/discover.caddy"
  grep -q '# published 候选' "$TMP/app/caddy/discover.caddy"
  grep -q 'devbox-b: 22→0.0.0.0:2222/tcp' "$TMP/app/caddy/discover.caddy"
}

@test "caddy-render: 三服务模板选择器（B 实例 host 渲染 /dsh /magpie /mcp 注入）" {
  SITES='[{"name":"devbox","template":"devbox-dsh","path":"/dsh","upstream":"devbox-dsh:8081","instance":"host"},{"name":"devbox-ttyd","template":"devbox-dsh","path":"/dsh/ttyd","upstream":"devbox-dsh:7681","instance":"host"},{"name":"magpie","template":"magpie-gw","path":"/magpie","upstream":"magpie-gw:3425","instance":"host"},{"name":"mcp","template":"mcp-gw","path":"/mcp","upstream":"mcp-gw:80","instance":"host"}]'
  run render "$SITES" true "$FIX/net-data" host
  [ "$status" -eq 0 ]
  grep -q 'handle_path /dsh/\* {' "$TMP/app/caddy/sites.caddy"
  grep -q 'reverse_proxy devbox-dsh:8081' "$TMP/app/caddy/sites.caddy"
  grep -q 'handle_path /dsh/ttyd/\* {' "$TMP/app/caddy/sites.caddy"
  grep -q 'reverse_proxy devbox-dsh:7681' "$TMP/app/caddy/sites.caddy"
  grep -q 'handle_path /magpie/\* {' "$TMP/app/caddy/sites.caddy"
  grep -q 'handle_path /mcp/\* {' "$TMP/app/caddy/sites.caddy"
  grep -q 'flush_interval -1' "$TMP/app/caddy/sites.caddy"
  grep -q 'redir @devbox_no_slash /dsh/ 301' "$TMP/app/caddy/sites.caddy"
}

@test "caddy-render: 实例隔离（A 实例 shared 零三服务路由+NET 页注入保持）" {
  SITES='[{"name":"devbox","template":"devbox-dsh","path":"/dsh","upstream":"devbox-dsh:8081","instance":"host"},{"name":"mcp","template":"mcp-gw","path":"/mcp","upstream":"mcp-gw:80","instance":"host"}]'
  run render "$SITES" true "$FIX/net-data" shared
  [ "$status" -eq 0 ]
  if grep -q 'handle_path /dsh/\*' "$TMP/app/caddy/sites.caddy"; then
    flunk "A 实例（shared）渲染了 host 专属服务路由——隔离破坏"
  fi
  if grep -q 'handle_path /mcp/\*' "$TMP/app/caddy/sites.caddy"; then
    flunk "A 实例（shared）渲染了 /mcp 路由——隔离破坏"
  fi
  grep -q 'handle_path /net/\*' "$TMP/app/caddy/sites.caddy"
}

@test "caddy-render: /report 注入（HEALTH_REPORT=true——裸 /report 301 内建）" {
  run render '[]' true
  [ "$status" -eq 0 ]
  grep -q '@report_no_slash path /report' "$TMP/app/caddy/sites.caddy"
  grep -q 'redir @report_no_slash /report/ 301' "$TMP/app/caddy/sites.caddy"
  grep -q 'handle_path /report/\* {' "$TMP/app/caddy/sites.caddy"
}

@test "caddy-render: HEALTH_REPORT=false 零注入" {
  run render '[]' true "$FIX/net-data" shared false
  [ "$status" -eq 0 ]
  if grep -q 'handle_path /report/\*' "$TMP/app/caddy/sites.caddy"; then
    flunk "HEALTH_REPORT=false 仍注入 /report 路由"
  fi
}
