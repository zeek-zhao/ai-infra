#!/usr/bin/env bats
# discover-check 断言（下沉测试）——net-page-render.py 夹具渲染：门状态/TS/ET/宿主条目/实例标注/原子替换
SCRIPTS_DIR="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)/scripts"
FIX="$BATS_TEST_DIRNAME/fixtures"

setup() {
  TMP="$(mktemp -d)"
  mkdir -p "$TMP/app/discover" "$TMP/app/net-page" "$TMP/net-data/reports"
  cp "$FIX/registry.json" "$TMP/app/discover/registry.json"
  cp "$FIX/net-data/reports/network-status.json" "$TMP/net-data/reports/network-status.json"
}
teardown() { rm -rf "$TMP"; }

render_page() { # render_page <net_mode>
  NET_DATA_DIR="$TMP/net-data" APP_DATA_DIR="$TMP/app" NET_MODE="$1" \
  DISCOVER_NETWORKS="ai-infra-net" HOST_LAN_IPS="10.22.67.214" NET_PAGE_REFRESH=60 \
  PAGE_TMPL="$SCRIPTS_DIR/render/net-page.tmpl" \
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
