#!/usr/bin/env bats
# discover-check 断言（下沉测试）——net-page-render.py 夹具渲染：门状态/TS/ET/宿主条目/实例标注/原子替换
SCRIPTS_DIR="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)/scripts"
FIX="$BATS_TEST_DIRNAME/fixtures"

setup() {
  TMP="$(mktemp -d)"
  mkdir -p "$TMP/app/discover" "$TMP/app/net-page" "$TMP/net-data/reports"
  cp "$FIX/registry.json" "$TMP/app/discover/registry.json"
  cp "$FIX/net-data/reports/network-status.json" "$TMP/net-data/reports/network-status.json"
  cp "$FIX/gates-probe.json" "$TMP/app/discover/gates-probe.json"
}
teardown() { rm -rf "$TMP"; }

render_page() { # render_page <net_mode> [caddy_sites_json] [gates_probe_json]
  NET_DATA_DIR="$TMP/net-data" APP_DATA_DIR="$TMP/app" NET_MODE="$1" \
  DISCOVER_NETWORKS="ai-infra-net" HOST_LAN_IPS="10.22.67.214" NET_PAGE_REFRESH=60 \
  CADDY_SITES="${2:-[]}" PAGE_TMPL="$SCRIPTS_DIR/render/net-page.tmpl" \
  python3 "$SCRIPTS_DIR/render/net-page-render.py"
}

@test "net-page-render: 区块渲染（门状态/TS/ET/宿主条目/实例标注 B）" {
  run render_page host
  [ "$status" -eq 0 ]
  grep -q 'gateway.test.ts.net' "$TMP/app/net-page/index.html"
  grep -q '10.126.126.11' "$TMP/app/net-page/index.html"
  grep -q 'host（宿主条目）' "$TMP/app/net-page/index.html"
  grep -q '10.22.67.214' "$TMP/app/net-page/index.html"
  grep -q 'B（host 消费' "$TMP/app/net-page/index.html"
  grep -q 'devbox-a' "$TMP/app/net-page/index.html"
  grep -q '凭据未决守卫跳过' "$TMP/app/net-page/index.html"
}

@test "net-page-render: 实例标注 A+模板标记零残留+原子文件（零半页态）" {
  run render_page shared
  [ "$status" -eq 0 ]
  grep -q 'A（shared 消费' "$TMP/app/net-page/index.html"
  if grep -q 'BEGIN_ROWS' "$TMP/app/net-page/index.html"; then
    flunk "模板循环标记残留（区块未渲染）"
  fi
  [ -f "$TMP/app/net-page/index.html" ]
  [ ! -f "$TMP/app/net-page/index.html.tmp" ]
}

@test "net-page-render: TS/ET 未就绪降级文案（状态表零 url 口径）" {
  printf '[{"gate": "Tailscale", "status": "未就绪", "url": "", "reason": "凭据待补", "hint": ""}]' \
    > "$TMP/net-data/reports/network-status.json"
  run render_page shared
  [ "$status" -eq 0 ]
  grep -q '未就绪' "$TMP/app/net-page/index.html"
}

@test "net-page-render: 门状态双列（实测态×状态表）+自查行+net 建议项注记" {
  run render_page shared
  [ "$status" -eq 0 ]
  grep -q '实测态（app 探针）' "$TMP/app/net-page/index.html"
  grep -q '● 就绪' "$TMP/app/net-page/index.html"
  grep -q '○ 未达（10.126.126.11/healthz）' "$TMP/app/net-page/index.html"
  grep -q 'prep 时点产物' "$TMP/app/net-page/index.html"
  grep -q 'net 域建议项' "$TMP/app/net-page/index.html"
  grep -q 'LAN（app 域）' "$TMP/app/net-page/index.html"
  grep -q '—（未启用/未采集）' "$TMP/app/net-page/index.html"
}

@test "net-page-render: 名录端口两列（容器内端口/对外映射）+端口缺省口径" {
  run render_page host
  [ "$status" -eq 0 ]
  grep -q '<th>容器内端口</th>' "$TMP/app/net-page/index.html"
  grep -q '<th>对外映射（宿主）</th>' "$TMP/app/net-page/index.html"
  grep -q '7681, 22' "$TMP/app/net-page/index.html"
  grep -q '7681/tcp, 2222/tcp' "$TMP/app/net-page/index.html"
}

@test "net-page-render: 服务卡片区（B 实例有卡——三服务链接/描述）" {
  SITES='[{"name":"devbox","template":"devbox-dsh","path":"/dsh","upstream":"devbox-dsh:8081","instance":"host","description":"devbox 开发终端与文件"},{"name":"magpie","template":"magpie-gw","path":"/magpie","upstream":"magpie-gw:3425","instance":"host","description":"magpie 网关"},{"name":"mcp","template":"mcp-gw","path":"/mcp","upstream":"mcp-gw:80","instance":"host","description":"MCP 聚合网关"}]'
  run render_page host "$SITES"
  [ "$status" -eq 0 ]
  grep -q '服务入口（本实例承载）' "$TMP/app/net-page/index.html"
  grep -q '<a href="/dsh/">/dsh/</a>' "$TMP/app/net-page/index.html"
  grep -q 'devbox 开发终端与文件' "$TMP/app/net-page/index.html"
  grep -q '<a href="/magpie/">/magpie/</a>' "$TMP/app/net-page/index.html"
  grep -q '<a href="/mcp/">/mcp/</a>' "$TMP/app/net-page/index.html"
}

@test "net-page-render: 实例隔离（A 实例 shared 零服务卡——区块整段摘除）" {
  SITES='[{"name":"devbox","template":"devbox-dsh","path":"/dsh","upstream":"devbox-dsh:8081","instance":"host","description":"devbox"}]'
  run render_page shared "$SITES"
  [ "$status" -eq 0 ]
  if grep -q '服务入口（本实例承载）' "$TMP/app/net-page/index.html"; then
    flunk "A 页渲染了服务卡——隔离口径破坏"
  fi
  if grep -q 'BEGIN_SECTION:services' "$TMP/app/net-page/index.html"; then
    flunk "空服务区块标记残留"
  fi
}

@test "health-probe --once: 逐容器矩阵（四组 24 行/1800x loopback×5/proc 在位/excluded 四行——B 全矩阵宿主验证）" {
  mkdir -p "$TMP/app/discover" "$TMP/app/reports" "$TMP/app/report" "$TMP/net-data/reports"
  cp "$FIX/net-data/reports/network-status.json" "$TMP/net-data/reports/network-status.json"
  cat > "$TMP/app/discover/registry.json" <<JSON
{"ts":"fixture","networks":["ai-infra-net"],"containers":[{"name":"devbox-dsh","network":"ai-infra-net","ip":"172.18.0.2","ports":[]},{"name":"magpie-gw","network":"ai-infra-net","ip":"172.18.0.3","ports":[]},{"name":"mcp-gw","network":"ai-infra-net","ip":"172.18.0.4","ports":[]},{"name":"host","network":"host","ip":"10.22.67.214","ports":[]}]}
JSON
  SITES='[{"name":"devbox","template":"devbox-dsh","path":"/dsh","upstream":"devbox-dsh:8081","instance":"host"},{"name":"devbox-ttyd","template":"devbox-dsh","path":"/dsh/ttyd","upstream":"devbox-dsh:7681","instance":"host"},{"name":"magpie","template":"magpie-gw","path":"/magpie","upstream":"magpie-gw:3425","instance":"host"},{"name":"mcp","template":"mcp-gw","path":"/mcp","upstream":"mcp-gw:80","instance":"host"}]'
  NET_DATA_DIR="$TMP/net-data" APP_DATA_DIR="$TMP/app" NET_MODE=host \
  LAN_PORT=8000 HEALTH_INTERVAL=60 HEALTH_ACCESS='{}' CADDY_SITES="$SITES" \
  python3 "$SCRIPTS_DIR/check/health-probe.py" --once
  [ -f "$TMP/app/reports/gateway-app-host-report.yaml" ]
  grep -q 'container: gateway-app-host' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q 'container: devbox-dsh' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q 'container: magpie-gw' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q 'container: mcp-gw' "$TMP/app/reports/gateway-app-host-report.yaml"
  [ "$(grep -c '^- container:' "$TMP/app/reports/gateway-app-host-report.yaml")" = "4" ]
  [ "$(grep -c 'service: ' "$TMP/app/reports/gateway-app-host-report.yaml")" = "24" ]
  [ "$(grep -c 'probe_form: "proc(loopback' "$TMP/app/reports/gateway-app-host-report.yaml")" = "5" ]
  grep -A5 'service: supergateway-github' "$TMP/app/reports/gateway-app-host-report.yaml" | grep -q 'status: ready'
  grep -A5 'service: dsh-web' "$TMP/app/reports/gateway-app-host-report.yaml" | grep -qE 'status: (ready|down)'
  grep -q 'item: gateway-net' "$TMP/app/reports/gateway-app-host-report.yaml"
  [ "$(grep -c 'APP_LAN_ENTRY' "$TMP/app/reports/gateway-app-host-report.yaml")" = "0" ]
  grep -q 'ts_url: "${APP_TS_ENTRY}/dsh/"' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q 'et_url: "${APP_ET_ENTRY}/dsh/"' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q '逐容器矩阵' "$TMP/app/report/index.html"
  grep -q '容器 devbox-dsh' "$TMP/app/report/index.html"
  grep -q 'internal 访问地址（信息性）' "$TMP/app/report/index.html"
  grep -q 'TS 入口（变量占位）' "$TMP/app/report/index.html"
  grep -q 'ET 入口（变量占位）' "$TMP/app/report/index.html"
  grep -q 'href="/dsh/"' "$TMP/app/report/index.html"
  grep -q 'internal_url: ' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q 'ts_url: "${APP_TS_ENTRY}/dsh/"' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q '宿主直连 internal 网段' "$TMP/app/reports/gateway-app-host-report.yaml"
}

@test "health-probe --once: 新增条目零改码复验（probe-svc 容器/条目→行 access 自动配套——动态闭环实证）" {
  mkdir -p "$TMP/app/discover" "$TMP/app/reports" "$TMP/app/report" "$TMP/net-data/reports"
  cat > "$TMP/app/discover/registry.json" <<JSON
{"ts":"fixture","networks":["ai-infra-net"],"containers":[{"name":"probe-svc","network":"ai-infra-net","ip":"172.18.0.9","ports":[{"PrivatePort":9090,"Type":"tcp"}]},{"name":"host","network":"host","ip":"10.22.67.214","ports":[]}]}
JSON
  SITES='[{"name":"probe-svc","path":"/probe-svc","upstream":"probe-svc:9090"}]'
  NET_DATA_DIR="$TMP/net-data" APP_DATA_DIR="$TMP/app" NET_MODE=host \
  LAN_PORT=8000 HEALTH_INTERVAL=60 HEALTH_ACCESS='{}' CADDY_SITES="$SITES" \
  python3 "$SCRIPTS_DIR/check/health-probe.py" --once
  grep -q 'container: probe-svc' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q 'service: probe-svc（动态通用组）' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q 'internal_url: "probe-svc 内 :9090 = 172.18.0.9:9090（宿主直连 internal 网段）"' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q 'ts_url: "${APP_TS_ENTRY}/probe-svc/"' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q 'et_url: "${APP_ET_ENTRY}/probe-svc/"' "$TMP/app/reports/gateway-app-host-report.yaml"
  grep -q 'href="/probe-svc/"' "$TMP/app/report/index.html"
}

@test "health-probe --once: A 实例对称（gateway-app-report.yaml——仅 app 组/proxy 行 excluded 如实/excluded 维持）" {
  mkdir -p "$TMP/app/discover" "$TMP/app/reports" "$TMP/app/report" "$TMP/net-data/reports"
  NET_DATA_DIR="$TMP/net-data" APP_DATA_DIR="$TMP/app" NET_MODE=shared \
  LAN_PORT=8000 HEALTH_INTERVAL=60 HEALTH_ACCESS='{}' \
  python3 "$SCRIPTS_DIR/check/health-probe.py" --once
  [ -f "$TMP/app/reports/gateway-app-report.yaml" ]
  [ "$(grep -c '^- container:' "$TMP/app/reports/gateway-app-report.yaml")" = "1" ]
  grep -q 'gateway-app（A 实例）' "$TMP/app/reports/gateway-app-report.yaml"
  grep -q 'gate-ts-network' "$TMP/app/reports/gateway-app-report.yaml"
  grep -q 'service: proxy-devbox' "$TMP/app/reports/gateway-app-report.yaml"
  python3 -c "import json;d=json.load(open('$TMP/app/discover/gates-probe.json'));assert d['gates']['ts']['ok'] is None and 'excluded' in d['gates']['ts']['addr']"
}
