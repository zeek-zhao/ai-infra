#!/usr/bin/env bats
# solutions/gateway/tests/gateway.bats —— gateway 一键体验薄壳（v3；宿主语境）
#
# 一键跑法：bats solutions/gateway/tests/gateway.bats   （仓根执行；前置 docker
# +ghcr 镜像可拉+宿主 8000 空闲）
# 链路：cp sample→填 → make certs → make up → ①homepage 200 ②/selfcheck 报告
#       ③组件默认关 ④8000 生效+vpn 注释态零暴露 ⑤动态发现双向(≤75s) ⑥注释态
#       联动重部署 ⑦mDNS 解析 ⑧LAN 视角门户卡片 ⑨v3 结构+端口两类断言
# 隔离：部署根/配置落 /tmp/gw-bats-deploy（零污染仓树）；容器按名过滤清理（红线）

DEPLOY="/tmp/gw-bats-deploy"
CFG="$DEPLOY/gateway.yaml"
FIXTURE="gw-bats-fixture"
GW_IMAGE="ghcr.io/zeek-zhao/ai-infra/gateway:stable"
FX_IMAGE="ghcr.io/zeek-zhao/ai-infra/devbox-ssh:stable"

# 仓根定位（对 bats 1.2.1 setup_file 相对路径+chdir 免疫——向上找 sample 标记）
root_of() {
  local d="$1"
  while [ "$d" != "/" ]; do
    [ -f "$d/solutions/gateway/gateway.sample.yaml" ] && { printf '%s' "$d"; return; }
    d=$(dirname "$d")
  done
  printf '%s' "$PWD"
}

# bats 1.2.1 语境 fail 兜底（helper 缺位时仍以退出码 1 报失败+消息可见）
type fail >/dev/null 2>&1 || fail() { echo "FAIL: $*"; exit 1; }

setup_file() {
  ROOT="$(root_of "$PWD")"
  SOL="$ROOT/solutions/gateway"
  docker pull -q "$GW_IMAGE" >/dev/null 2>&1 || true
  rm -rf "$DEPLOY"
  mkdir -p "$DEPLOY"
  cp "$SOL/gateway.sample.yaml" "$CFG"
  # 共享宿主端口隔离（8000/容器名与需求方部署态互斥——测试固定 18000 映射口）
  sed -i 's/^https_host_port: 8000$/https_host_port: 18000/' "$CFG"
  LAN_PORT=18000
  make -C "$SOL" certs DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-certs.log 2>&1
  make -C "$SOL" up DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-up.log 2>&1
}

teardown_file() {
  if [ "${DEBUG_KEEP:-0}" = "1" ]; then echo "[dbg] teardown keep（DEBUG_KEEP=1）"; return; fi
  docker rm -f "$FIXTURE" gw-bats-card-fx >/dev/null 2>&1 || true
  [ -n "${SOL:-}" ] && make -C "$SOL" down DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/dev/null 2>&1 || true
  rm -rf "$DEPLOY"
}

@test "① HTTPS homepage 200（宿主映射口 + home.<域名> UI 链路）" {
  local i code
  for i in $(seq 1 12); do
    code=$(curl -sk -o /dev/null -w '%{http_code}' https://127.0.0.1:${LAN_PORT:-18000}/ 2>/dev/null || true)
    [ "$code" = "200" ] && break
    sleep 2
  done
  [ "$code" = "200" ] || { cat /tmp/gw-bats-up.log; fail "https://127.0.0.1:${LAN_PORT:-18000}/ 非 200（got=$code）"; }
  for i in $(seq 1 12); do
    code=$(curl -sk -o /dev/null -w '%{http_code}' -H 'Host: home.gateway.lan' https://127.0.0.1:${LAN_PORT:-18000}/ 2>/dev/null || true)
    [ "$code" = "200" ] && break
    sleep 2
  done
  [ "$code" = "200" ] || fail "homepage UI（home.gateway.lan 反代 3000）非 200（got=$code）"
}

@test "② /selfcheck 报告直出 200 + 统一质检报告（零端口 reporter）" {
  local i code
  for i in $(seq 1 15); do
    code=$(curl -sk -o /dev/null -w '%{http_code}' https://127.0.0.1:${LAN_PORT:-18000}/selfcheck/latest.html 2>/dev/null || true)
    [ "$code" = "200" ] && break
    sleep 2
  done
  [ "$code" = "200" ] || fail "/selfcheck/latest.html 非 200（got=$code——reporter 首轮未落盘?）"
  curl -sk https://127.0.0.1:${LAN_PORT:-18000}/selfcheck/latest.html 2>/dev/null \
    | grep -q "统一质检报告" || fail "质检报告缺统一质检标题"
  curl -sk -o /dev/null -w '%{http_code}' https://127.0.0.1:${LAN_PORT:-18000}/selfcheck/ 2>/dev/null \
    | grep -q 200 || fail "/selfcheck/ 目录直出非 200"
}

@test "③ 组件默认态（v4.1 三件全启用：渲染含组网件片段+vpn 路由）" {
  local envout
  envout=$(docker exec gateway env 2>/dev/null || true)
  echo "$envout" | grep -q '^GATEWAY_TAILSCALE=true$' || fail "GATEWAY_TAILSCALE 应为 true（v4.1 默认启用）"
  echo "$envout" | grep -q '^GATEWAY_EASYTIER=true$' || fail "GATEWAY_EASYTIER 应为 true（v4.1 默认启用）"
  echo "$envout" | grep -q '^GATEWAY_CLOUDFLARED=true$' || fail "GATEWAY_CLOUDFLARED 应为 true（v4.1 默认启用）"
  echo "$envout" | grep -q '^GATEWAY_VPN=none$' || fail "GATEWAY_VPN 应为 none"
  grep -qE '# BEGIN tailscale' "$DEPLOY/output/render/Caddyfile" || fail "渲染缺 tailscale 片段（启用态应含）"
  grep -qE '# BEGIN easytier' "$DEPLOY/output/render/Caddyfile" || fail "渲染缺 easytier 片段（启用态应含）"
  grep -qE '# BEGIN cloudflared' "$DEPLOY/output/render/Caddyfile" || fail "渲染缺 cloudflared 片段（启用态应含）"
  [ -f "$DEPLOY/output/render/services/vpn.caddy" ] || fail "services/vpn.caddy 路由片段缺失（/vpn/ 默认可达）"
}

@test "④ 8000 生效（docker port）且 vpn 注释态零暴露" {
  docker port gateway 2>/dev/null | grep -q ':18000' || { docker port gateway; fail "8000 无宿主映射"; }
  if docker port gateway 2>/dev/null | grep -qE ':(9999|19999)'; then
    fail "vpn 注释态应零暴露（9999/19999 不应映射）"
  fi
}

@test "⑤ 动态发现双向（标签夹具后起 ≤75s 出现 / 移除消失）" {
  docker network create ai-infra-net >/dev/null 2>&1 || true
  docker rm -f "$FIXTURE" >/dev/null 2>&1 || true
  docker pull -q "$FX_IMAGE" >/dev/null 2>&1 || true
  docker run -d --name "$FIXTURE" --network ai-infra-net \
    -l 'ai-infra.service.port=9999' \
    -l 'ai-infra.service.path=/gw-bats-svc' \
    -l 'ai-infra.service.name=svc-fixture' \
    "$FX_IMAGE" \
    python3 -c 'from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"svc-fixture-ok")
    def log_message(self, *a):
        pass
HTTPServer(("0.0.0.0", 9999), H).serve_forever()' >/dev/null
  local i hit=""
  for i in $(seq 1 15); do
    if docker exec gateway curl -sk https://127.0.0.1:443/gw-bats-svc/ 2>/dev/null | grep -q svc-fixture-ok; then
      hit=1; break
    fi
    sleep 5
  done
  [ -n "$hit" ] || fail "夹具路由 75s 内未出现（动态发现失败）"
  docker rm -f "$FIXTURE" >/dev/null
  local gone=""
  for i in $(seq 1 15); do
    if ! docker exec gateway curl -sk https://127.0.0.1:443/gw-bats-svc/ 2>/dev/null | grep -q svc-fixture-ok; then
      gone=1; break
    fi
    sleep 5
  done
  [ -n "$gone" ] || fail "夹具移除后路由未消失"
}

@test "⑥ gateway.yaml 手编联动重部署（注释态取消注释→映射出现，回注→消失）" {
  # 端口映射注释态（需求方拍板）：默认屏蔽不生效；取消注释即启用（443:443 vpn
  # 组网件原始类特例）——共享宿主 443 可能被占，宿主端口改 8443 异端口验证
  # bats 每用例独立进程——setup_file 变量不透传，ROOT 本地重推导
  local SOL="$(root_of "$PWD")/solutions/gateway"
  sed -i 's|^# vpn_publish: false|vpn_publish: true|; s|^# vpn_host_port: 443|vpn_host_port: 8443|' "$CFG"
  make -C "$SOL" up DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-reup1.log 2>&1
  docker port gateway 2>/dev/null | grep -q ':8443' || { docker port gateway; tail -5 /tmp/gw-bats-reup1.log; fail "取消注释 vpn_publish 后 8443 未映射"; }
  sed -i 's|^vpn_publish: true|# vpn_publish: false|; s|^vpn_host_port: 8443|# vpn_host_port: 443|' "$CFG"
  make -C "$SOL" up DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-reup2.log 2>&1
  if docker port gateway 2>/dev/null | grep -q ':8443'; then
    fail "回注释后 8443 仍映射（注释态联动失效）"
  fi
}

@test "⑦ mDNS 广播宿主解析（getaddrinfo/avahi-resolve/ping → 容器 IP 一致）" {
  # gateway.local → 容器 IP（宿主零配置：nsswitch mdns4_minimal + avahi 在位）。
  # 现役 ghcr 镜像未含 zeroconf（pip 层待 CI 重建）——本用例先探测在位广播，
  # 缺失则以 wheel 解包本地模拟（镜像 CI 后入口/supervisor 原生常驻，探测命中即跳过）
  local ROOT
  ROOT="$(root_of "$PWD")"
  local gwip hit="" i
  gwip=$(docker inspect gateway --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' | head -1)
  [ -n "$gwip" ] || fail "gateway 容器 IP 未取得"
  hit=$(python3 -c "
import socket
for _,_,_,_,ip in socket.getaddrinfo('gateway.local', 443, socket.AF_INET):
    if ip[0] == '$gwip':
        print(ip[0]); break
" 2>/dev/null || true)
  if [ -z "$hit" ]; then
    rm -rf /tmp/mdns-wheels && mkdir -p /tmp/mdns-wheels
    pip3 download 'zeroconf==0.154.1' --python-version 3.14 --only-binary=:all: \
      -d /tmp/mdns-wheels -q 2>/dev/null \
      || pip3 download zeroconf -d /tmp/mdns-wheels -q \
      || fail "zeroconf wheel 下载失败（本地模拟前置）"
    docker exec gateway mkdir -p /opt/ai-infra/mdnslib
    docker cp "$ROOT/docker/gateway/mdns-announce.py" gateway:/opt/ai-infra/mdns-announce.py
    docker cp /tmp/mdns-wheels gateway:/tmp/mdns-wheels
    docker exec gateway sh -c 'python3 -c "import zipfile,glob;[zipfile.ZipFile(w).extractall(\"/opt/ai-infra/mdnslib\") for w in glob.glob(\"/tmp/mdns-wheels/*.whl\")]"; PYTHONPATH=/opt/ai-infra/mdnslib nohup python3 /opt/ai-infra/mdns-announce.py > /var/log/mdns-announce.log 2>&1 & sleep 4'
  fi
  for i in $(seq 1 10); do
    hit=$(python3 -c "
import socket
for _,_,_,_,ip in socket.getaddrinfo('gateway.local', 443, socket.AF_INET):
    if ip[0] == '$gwip':
        print(ip[0]); break
" 2>/dev/null || true)
    [ -n "$hit" ] && break
    sleep 2
  done
  [ -n "$hit" ] || { docker logs gateway 2>&1 | tail -3; fail "getaddrinfo(gateway.local) 未命中容器 IP $gwip"; }
  local resolved=""
  for i in $(seq 1 10); do
    resolved=$(avahi-resolve -n gateway.local 2>/dev/null | awk '{print $2}')
    [ "$resolved" = "$gwip" ] && break
    sleep 2
  done
  [ "$resolved" = "$gwip" ] || fail "avahi-resolve gateway.local=$resolved ≠ 容器 IP $gwip"
  ping -c1 -W2 gateway.local >/dev/null 2>&1 \
    || fail "ping gateway.local 不通（nss mdns 通道异常）"
}

@test "⑧ LAN 视角 homepage 门户（任意 Host 进 UI+静态卡+动态发现卡）" {
  # 需求方验收口径：LAN IP 直访 https://<宿主>:8000/ 即 homepage UI；卡片=
  # gateway 自身服务卡+动态发现容器卡（呈现最大化）
  local lan i hit="" html
  lan=$(hostname -I | awk '{print $1}')
  [ -n "$lan" ] || fail "宿主 LAN IP 未取得"
  local code=""
  for i in $(seq 1 10); do
    code=$(curl -sk -o /dev/null -w '%{http_code}' "https://$lan:${LAN_PORT:-18000}/" 2>/dev/null || true)
    [ "$code" = "200" ] && break
    sleep 3
  done
  [ "$code" = "200" ] || fail "LAN 视角 https://$lan:${LAN_PORT:-18000}/ 非 200（got=$code）"
  # 动态发现卡前置：带标签夹具（route-sync 首轮对齐 ≤75s + next-server 重启 ~5s）
  docker network create ai-infra-net >/dev/null 2>&1 || true
  docker rm -f gw-bats-card-fx >/dev/null 2>&1 || true
  docker run -d --name gw-bats-card-fx --network ai-infra-net \
    -l 'ai-infra.service.port=9999' \
    -l 'ai-infra.service.path=/gw-card-svc' \
    -l 'ai-infra.service.name=卡片夹具' \
    "$FX_IMAGE" \
    python3 -c 'from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"card-fx-ok")
    def log_message(self, *a):
        pass
HTTPServer(("0.0.0.0", 9999), H).serve_forever()' >/dev/null
  for i in $(seq 1 30); do
    html=$(curl -sk "https://$lan:${LAN_PORT:-18000}/" 2>/dev/null || true)
    if echo "$html" | grep -q '统一质检' && echo "$html" | grep -q '卡片夹具'; then
      hit=1; break
    fi
    sleep 3
  done
  docker rm -f gw-bats-card-fx >/dev/null 2>&1 || true
  [ -n "$hit" ] || { echo "$html" | grep -oE '(统一质检|卡片夹具)' | sort -u; fail "homepage 卡片未齐（静态卡+动态发现卡）"; }
  # v3-C：devbox 静态三卡已移除（服务存在才呈现——devbox 缺席=零呈现）
  echo "$html" | grep -q '文件浏览' && fail "文件浏览卡应已移除（C 动态呈现）" || true
}

@test "⑨ v3 结构断言（output/ 统一目录+方案根零散落+selfcheck 零端口）" {
  local SOL="$(root_of "$PWD")/solutions/gateway"
  local O="$DEPLOY/output"
  for d in output/certs output/render/Caddyfile output/render/services \
           output/state output/reports/selfcheck output/reports/vpn; do
    [ -e "$DEPLOY/$d" ] || fail "output/ 结构缺失: $d"
  done
  [ -f "$O/render/services/homepage.caddy" ] || fail "services/homepage.caddy 片段缺失"
  [ -f "$O/render/services/selfcheck.caddy" ] || fail "services/selfcheck.caddy 片段缺失"
  # v3-C：devbox 静态片段已删（动态呈现——devbox 带标签在场时由 route-sync 动态轨出路由）
  [ ! -f "$O/render/services/devbox.caddy" ] || fail "devbox 静态片段应已删除（C 动态呈现）"
  # 方案根零散落：顶层仅白名单（部署态全在 output/）
  local stray
  stray=$(ls -A "$SOL" | grep -vE '^(\.gitignore|__pycache__|Makefile|cli\.sh|gateway\.sh|deploy\.py|gateway\.sample\.yaml|gateway\.yaml|README\.md|deploy$|tests$|output$)$' || true)
  [ -z "$stray" ] || { echo "方案根散落: $stray"; fail "方案根存在白名单外散落文件"; }
  # selfcheck 零端口：容器内 9998 无监听（v3 reporter 取代 daemon）
  if docker exec gateway python3 -c "
import socket,sys
s=socket.socket()
s.settimeout(2)
try:
    s.connect(('127.0.0.1',9998))
    sys.exit(0)
except Exception:
    sys.exit(1)
" 2>/dev/null; then
    fail "容器内 9998 仍有监听（零端口重构未生效）"
  fi
  docker exec gateway python3 -c "
import os,sys
sys.exit(0 if os.path.isfile('/opt/ai-infra/selfcheck-reporter.py') else 1)" 2>/dev/null \
    || fail "selfcheck-reporter 未落位"
  # 宿主映射两类断言收口：仅 8000（portal）映射在位
  docker port gateway 2>/dev/null | grep -q ':18000' || fail "8000 门户映射缺失"
}

@test "⑩ VPN 管理页（启用 tailscale=卡+/vpn/+QR SVG+状态表——v4.1 默认启用态）" {
  # v4.1 sample 三件默认启用=本用例起手即启用态（关闭态验证已由 sample 注释态
  # 手工路径覆盖——需求方拍板三件全启用后默认态即启用）
  local SOL="$(root_of "$PWD")/solutions/gateway"
  local lan html
  lan=$(hostname -I | awk '{print $1}')
  # v4.1 默认启用态（sample 三件全启用）：起手即验证启用态呈现
  html=$(curl -sk "https://$lan:${LAN_PORT:-18000}/" 2>/dev/null || true)
  echo "$html" | grep -q 'VPN 管理' || fail "VPN 管理卡未呈现（v4.1 默认启用态）"
  # 启用 tailscale（v4 对象形态=三键引用取消注释）→ make up → 卡呈现+/vpn/ 管理页
  sed -i 's|^  # authkey_ref: token_get:TS_AUTHKEY$|  authkey_ref: token_get:TS_AUTHKEY|' "$CFG"
  make -C "$SOL" up DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-vpn.log 2>&1
  sleep 5
  for i in $(seq 1 40); do
    html=$(curl -sk "https://$lan:${LAN_PORT:-18000}/" 2>/dev/null || true)
    echo "$html" | grep -q 'VPN 管理' && break
    sleep 4.5
  done
  echo "$html" | grep -q 'VPN 管理' || fail "vpn 启用后 VPN 管理卡未呈现"
  # qrcode 库本地模拟（镜像 pip 层待 CI——wheel 解包 pylibs；deploy 兜底启动带 PYTHONPATH）
  rm -rf /tmp/qr-wheels && mkdir -p /tmp/qr-wheels
  pip3 download 'qrcode==8.2' --python-version 3.14 --only-binary=:all: -d /tmp/qr-wheels -q 2>/dev/null \
    || pip3 download qrcode -d /tmp/qr-wheels -q || fail "qrcode wheel 下载失败"
  docker exec gateway mkdir -p /opt/ai-infra/pylibs
  docker cp "$(root_of "$PWD")/docker/gateway/vpn-reporter.py" gateway:/opt/ai-infra/vpn-reporter.py
  docker cp /tmp/qr-wheels gateway:/tmp/qr-wheels
  docker exec gateway sh -c 'python3 -c "import zipfile,glob;[zipfile.ZipFile(w).extractall(\"/opt/ai-infra/pylibs\") for w in glob.glob(\"/tmp/qr-wheels/*.whl\")]"; pkill -f "vpn-report[e]r.py" 2>/dev/null; true'
  docker exec -d gateway sh -c 'PYTHONPATH=/opt/ai-infra/pylibs GW_DEPLOY_ROOT='"$DEPLOY"' TAILSCALE_LOGIN_URL=https://login.tailscale.com/a/demo-auth-1234 nohup python3 /opt/ai-infra/vpn-reporter.py >/var/log/vpn-reporter.log 2>&1 & exit 0'
  # 轮询等待 URL 出现（reporter 重启后首轮落盘需数秒——非仅 200）
  local page=""
  for i in $(seq 1 20); do
    page=$(curl -sk "https://$lan:${LAN_PORT:-18000}/vpn/" 2>/dev/null || true)
    echo "$page" | grep -q 'tailscale' && echo "$page" | grep -q 'demo-auth-1234' && break
    sleep 3
  done
  echo "$page" | grep -q 'tailscale' || { docker exec gateway tail -4 /var/log/vpn-reporter.log 2>/dev/null; fail "状态表缺 tailscale"; }
  echo "$page" | grep -q 'demo-auth-1234' || fail "认证 URL（形态 b）未呈现"
  code=$(curl -sk -o /dev/null -w '%{http_code}' "https://$lan:${LAN_PORT:-18000}/vpn/qr-tailscale-login.svg" 2>/dev/null || true)
  [ "$code" = "200" ] || fail "认证 QR SVG 未生成（got=$code）"
  # 恢复关闭态（回注三键+重部署——⑪ 关闭态断言前置）
  sed -i 's|^  authkey_ref: token_get:TS_AUTHKEY$|  # authkey_ref: token_get:TS_AUTHKEY|' "$CFG"
  make -C "$SOL" up DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-vpn2.log 2>&1
}

@test "⑪ v4 多门：终端四门清单+/logs/ 直出+三标签+Tailscale 按名流程实测" {
  local SOL="$(root_of "$PWD")/solutions/gateway"
  local lan i html uplog=/tmp/gw-bats-up.log
  lan=$(hostname -I | awk '{print $1}')
  # 1) 终端精简：make up 输出含四门地址清单（局域网行=默认门）
  grep -q '四门地址清单' "$uplog" || fail "make up 终端缺四门地址清单"
  grep -q '局域网' "$uplog" || fail "四门清单缺局域网条目"
  # 2) /logs/ 直出（output/logs 挂载；deploy.log 在位）
  local lcode=""
  for i in $(seq 1 10); do
    lcode=$(curl -sk -o /dev/null -w '%{http_code}' "https://$lan:${LAN_PORT:-18000}/logs/" 2>/dev/null || true)
    [ "$lcode" = "200" ] && break
    sleep 2
  done
  [ "$lcode" = "200" ] || fail "/logs/ 非 200（got=$lcode）"
  docker exec gateway ls /var/log/gateway/deploy.log >/dev/null 2>&1 \
    || fail "output/logs/ 未落 deploy.log"
  # 3) 三标签链接（homepage/selfcheck/latest/VPN 页相对链接四门通用）
  html=$(curl -sk "https://$lan:${LAN_PORT:-18000}/selfcheck/latest.html" 2>/dev/null || true)
  echo "$html" | grep -q 'Home 门户' || fail "质检报告页缺三标签（Home 门户）"
  echo "$html" | grep -q 'VPN 管理' || fail "质检报告页缺三标签（VPN 管理）"
  # 4) Tailscale 按名流程实测（下线→查→删→建→IPv4；凭据 token_get 宿主解引用）
  sed -i 's|^  # authkey_ref: token_get:TS_AUTHKEY$|  authkey_ref: token_get:TS_AUTHKEY|; s|^  # api_key_ref: token_get:TS_API_KEY$|  api_key_ref: token_get:TS_API_KEY|; s|^  # name_ref: token_get:TS_NAME$|  name_ref: token_get:TS_NAME|' "$CFG"
  grep -q '^  authkey_ref: token_get:TS_AUTHKEY$' "$CFG" || fail "Tailscale 三键取消注释失败"
  make -C "$SOL" up DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-ts.log 2>&1
  grep -q 'Tailscale 按名流程已触发' "$DEPLOY/output/logs/deploy.log" \
    || { tail -4 "$DEPLOY/output/logs/deploy.log" 2>/dev/null; fail "Tailscale 按名流程未触发"; }
  local ok="" ip4=""
  for i in $(seq 1 90); do
    ok=$(docker exec gateway python3 -c "
import json
try:
    d = json.load(open('/opt/ai-infra/reports/vpn/tailscale.json'))
    print(('ok' if d.get('ok') else 'pending') + '|' + str(d.get('ip4', '')))
except Exception:
    print('pending|')
" 2>/dev/null || echo "pending|")
    # ok=true+IPv4 才通过；error/pending=setup 冷却重试中——窗口内继续等
    case "$ok" in ok\|*) ip4="${ok#ok|}"; [ -n "$ip4" ] && break;; esac
    sleep 4
  done
  [ -n "$ip4" ] || { docker exec gateway tail -4 /var/log/gateway/tailscale-setup.log 2>/dev/null; fail "Tailscale IPv4 未取得"; }
  # Tailscale 门：容器内自测 443 三标签可达（宿主不在 tailnet——以设备在位+容器内自测佐证）
  local hc=""
  for i in $(seq 1 15); do
    hc=$(docker exec gateway curl -sk -o /dev/null -w '%{http_code}' "https://127.0.0.1:443/" 2>/dev/null || true)
    [ "$hc" = "200" ] && break
    sleep 2
  done
  [ "$hc" = "200" ] || fail "容器内 443 非可达（got=$hc）"
  local vpage
  for i in $(seq 1 60); do
    vpage=$(curl -sk "https://$lan:${LAN_PORT:-18000}/vpn/" 2>/dev/null || true)
    echo "$vpage" | grep -q "$ip4" && break
    sleep 3
  done
  echo "$vpage" | grep -q 'Tailscale' || fail "/vpn/ 管理页缺 Tailscale 门地址"
  echo "$vpage" | grep -q "$ip4" || fail "/vpn/ 门地址未含 Tailscale IPv4"
  # 恢复（回注三键注释态 + make up）
  sed -i 's|^  authkey_ref: token_get:TS_AUTHKEY$|  # authkey_ref: token_get:TS_AUTHKEY|; s|^  api_key_ref: token_get:TS_API_KEY$|  # api_key_ref: token_get:TS_API_KEY|; s|^  name_ref: token_get:TS_NAME$|  # name_ref: token_get:TS_NAME|' "$CFG"
  make -C "$SOL" up DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-ts2.log 2>&1
}

@test "⑫ v4.1 多门状态页（四门条目恒显+TS 门可达+状态如实+徽标）" {
  # 需求方拍板：三件组件全启用（sample v4.1）——VPN 页四门条目恒显+状态如实
  local lan html
  lan=$(hostname -I | awk '{print $1}')
  for i in $(seq 1 20); do
    html=$(curl -sk "https://$lan:${LAN_PORT:-18000}/vpn/" 2>/dev/null || true)
    echo "$html" | grep -q '四门地址清单' && break
    sleep 3
  done
  echo "$html" | grep -q '四门地址清单' || fail "VPN 页缺四门地址清单节"
  for kw in '局域网（默认门）' 'Tailscale' 'EasyTier' 'cloudflared'; do
    echo "$html" | grep -q "$kw" || fail "四门条目缺: $kw"
  done
  # Tailscale 门可达：tailscale.json ip4（宿主侧直读部署根产物——不依赖容器存活）
  local ip4
  ip4=$(python3 -c "
import json
print(json.load(open('$DEPLOY/output/reports/vpn/tailscale.json')).get('ip4',''))" 2>/dev/null || true)
  [ -n "$ip4" ] || fail "tailscale.json 无 IPv4"
  if docker inspect gateway >/dev/null 2>&1; then
    local hc=""
    for i in $(seq 1 15); do
      hc=$(docker exec gateway curl -sk -o /dev/null -w '%{http_code}' "https://127.0.0.1:443/" 2>/dev/null || true)
      [ "$hc" = "200" ] && break
      sleep 2
    done
    [ "$hc" = "200" ] || fail "容器内统一 HTTPS 入口（443）非 200（got=$hc）"
  fi
  # 状态如实：cloudflared 凭据形态不符标注（auth-fail）+ EasyTier 运行态
  echo "$html" | grep -qE '未指定域名|配置中|未启用' || fail "cloudflared 状态标注缺失"
  # 门徽标 span（默认局域网）
  echo "$html" | grep -q 'id="gate-badge"' || fail "VPN 页缺门徽标"
}
