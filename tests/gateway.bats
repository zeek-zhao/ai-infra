#!/usr/bin/env bats
# tests/gateway.bats —— gateway 一键体验薄壳（P0-5 核心断言；宿主语境）
#
# 一键跑法：bats tests/gateway.bats   （仓根执行；前置 docker+ghcr 镜像可拉+8000 空闲）
# 链路：cp sample→填 → make certs → make up → ①homepage 200 ②/selfcheck 200
#       ③组件默认关 ④8000 映射生效+vpn 零暴露 ⑤动态发现双向(≤75s) ⑥手编联动重部署
# 隔离：部署根/配置落 /tmp/gw-bats-deploy（零污染仓树）；容器按名过滤清理（红线）

DEPLOY="/tmp/gw-bats-deploy"
CFG="$DEPLOY/gateway.yaml"
FIXTURE="gw-bats-fixture"
GW_IMAGE="ghcr.io/zeek-zhao/ai-infra/gateway:stable"
FX_IMAGE="ghcr.io/zeek-zhao/ai-infra/devbox-ssh:stable"

setup_file() {
  # bats 顶层 BASH_SOURCE/BATS_TEST_DIRNAME 不可靠——用 BATS_TEST_FILENAME 推导
  ROOT="$(CDPATH= cd -- "$(dirname -- "$BATS_TEST_FILENAME")/.." && pwd)"
  SOL="$ROOT/solutions/gateway"
  docker pull -q "$GW_IMAGE" >/dev/null 2>&1 || true
  rm -rf "$DEPLOY"
  mkdir -p "$DEPLOY"
  cp "$SOL/gateway.sample.yaml" "$CFG"
  sed -i "s|<ORG>|zeek-zhao|g" "$CFG"
  make -C "$SOL" certs DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-certs.log 2>&1
  make -C "$SOL" up DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-up.log 2>&1
}

teardown_file() {
  docker rm -f "$FIXTURE" >/dev/null 2>&1 || true
  [ -n "$SOL" ] && make -C "$SOL" down DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/dev/null 2>&1 || true
  rm -rf "$DEPLOY"
}

@test "① HTTPS homepage 200（宿主映射口 + home.<域名> UI 链路）" {
  local i code
  for i in $(seq 1 12); do
    code=$(curl -sk -o /dev/null -w '%{http_code}' https://127.0.0.1:8000/ 2>/dev/null || true)
    [ "$code" = "200" ] && break
    sleep 2
  done
  [ "$code" = "200" ] || { cat /tmp/gw-bats-up.log; fail "https://127.0.0.1:8000/ 非 200（got=$code）"; }
  for i in $(seq 1 12); do
    code=$(curl -sk -o /dev/null -w '%{http_code}' -H 'Host: home.gateway.lan' https://127.0.0.1:8000/ 2>/dev/null || true)
    [ "$code" = "200" ] && break
    sleep 2
  done
  [ "$code" = "200" ] || fail "homepage UI（home.gateway.lan 反代 3000）非 200（got=$code）"
}

@test "② /selfcheck 200 + 统一质检报告" {
  local i code
  for i in $(seq 1 10); do
    code=$(curl -sk -o /dev/null -w '%{http_code}' https://127.0.0.1:8000/selfcheck/ 2>/dev/null || true)
    [ "$code" = "200" ] && break
    sleep 2
  done
  [ "$code" = "200" ] || fail "/selfcheck 非 200（got=$code）"
  curl -sk https://127.0.0.1:8000/selfcheck/ 2>/dev/null | grep -q "统一质检报告" \
    || fail "/selfcheck 报告缺统一质检标题"
}

@test "③ 组件默认关（组网件 env=false/none + 渲染无组网件片段）" {
  local envout
  envout=$(docker exec gateway env 2>/dev/null || true)
  echo "$envout" | grep -q '^GATEWAY_TAILSCALE=false$' || fail "GATEWAY_TAILSCALE 应为 false"
  echo "$envout" | grep -q '^GATEWAY_EASYTIER=false$' || fail "GATEWAY_EASYTIER 应为 false"
  echo "$envout" | grep -q '^GATEWAY_CLOUDFLARED=false$' || fail "GATEWAY_CLOUDFLARED 应为 false"
  echo "$envout" | grep -q '^GATEWAY_VPN=none$' || fail "GATEWAY_VPN 应为 none"
  if grep -qE '# BEGIN (tailscale|easytier|cloudflared|vpn)' "$DEPLOY/gateway/render/Caddyfile"; then
    fail "默认渲染不应含组网件片段"
  fi
}

@test "④ 8000 映射生效（docker port）且 vpn 默认零暴露" {
  docker port gateway 2>/dev/null | grep -q '8000/tcp' || { docker port gateway; fail "8000 无宿主映射"; }
  if docker port gateway 2>/dev/null | grep -q '9999/tcp'; then
    fail "vpn 默认应零暴露（9999 不应映射）"
  fi
}

@test "⑤ 动态发现双向（标签夹具后起 ≤75s 出现 / 移除消失）" {
  docker network create ai-infra-net >/dev/null 2>&1 || true
  docker rm -f "$FIXTURE" >/dev/null 2>&1 || true
  docker pull -q "$FX_IMAGE" >/dev/null 2>&1 || true
  docker run -d --name "$FIXTURE" --network ai-infra-net \
    -l 'ai-infra.service.port=9999' \
    -l 'ai-infra.service.path=/gw-bats-svc' \
    -l 'ai-infra.service.name=gw-bats-fixture' \
    "$FX_IMAGE" \
    python3 -c 'from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"gw-bats-fixture-ok")
    def log_message(self, *a):
        pass
HTTPServer(("0.0.0.0", 9999), H).serve_forever()' >/dev/null
  local i hit=""
  for i in $(seq 1 15); do
    if docker exec gateway curl -sk https://127.0.0.1:8000/gw-bats-svc/ 2>/dev/null | grep -q gw-bats-fixture-ok; then
      hit=1; break
    fi
    sleep 5
  done
  [ -n "$hit" ] || fail "夹具路由 75s 内未出现（动态发现失败）"
  docker rm -f "$FIXTURE" >/dev/null
  local gone=""
  for i in $(seq 1 15); do
    if ! docker exec gateway curl -sk https://127.0.0.1:8000/gw-bats-svc/ 2>/dev/null | grep -q gw-bats-fixture-ok; then
      gone=1; break
    fi
    sleep 5
  done
  [ -n "$gone" ] || fail "夹具移除后路由未消失"
}

@test "⑥ gateway.yaml 手编联动重部署（注释态取消注释→映射出现，回注→消失）" {
  # 端口映射注释态（需求方拍板）：默认屏蔽不生效；取消注释即启用（9999:9999 vpn
  # 组网件入口）——共享宿主 9999 可能被其他方案容器占用，宿主端口改 19999 异端口
  # bats 每用例独立进程——setup_file 变量不透传，ROOT 本地重推导
  local SOL="$(CDPATH= cd -- "$(dirname -- "$BATS_TEST_FILENAME")/.." && pwd)/solutions/gateway"
  sed -i 's|^# vpn_publish: false|vpn_publish: true|; s|^# vpn_host_port: 9999|vpn_host_port: 19999|' "$CFG"
  make -C "$SOL" up DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-reup1.log 2>&1
  docker port gateway 2>/dev/null | grep -q ':19999' || { docker port gateway; tail -5 /tmp/gw-bats-reup1.log; fail "取消注释 vpn_publish 后 19999 未映射"; }
  sed -i 's|^vpn_publish: true|# vpn_publish: false|; s|^vpn_host_port: 19999|# vpn_host_port: 9999|' "$CFG"
  make -C "$SOL" up DEPLOY_ROOT="$DEPLOY" CONFIG_YAML="$CFG" >/tmp/gw-bats-reup2.log 2>&1
  if docker port gateway 2>/dev/null | grep -q ':19999'; then
    fail "回注释后 19999 仍映射（注释态联动失效）"
  fi
}

@test "⑦ mDNS 广播宿主解析（getaddrinfo/avahi-resolve/ping → 容器 IP 一致）" {
  # gateway.local → 容器 IP（宿主零配置：nsswitch mdns4_minimal + avahi 在位）。
  # 现役 ghcr 镜像未含 zeroconf（pip 层待 CI 重建）——本用例先探测在位广播，
  # 缺失则以 wheel 解包本地模拟（镜像 CI 后入口/supervisor 原生常驻，探测命中即跳过）
  local ROOT="$(CDPATH= cd -- "$(dirname -- "$BATS_TEST_FILENAME")/.." && pwd)"
  local gwip hit="" i
  gwip=$(docker inspect gateway --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' | head -1)
  [ -n "$gwip" ] || fail "gateway 容器 IP 未取得"
  hit=$(python3 -c "
import socket
for _,_,_,_,ip in socket.getaddrinfo('gateway.local', 80, socket.AF_INET):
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
for _,_,_,_,ip in socket.getaddrinfo('gateway.local', 80, socket.AF_INET):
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
  # 需求方验收口径：LAN IP 直访 https://<宿主>:8000/ 即 homepage UI（不再是
  # respond 兜底页）；卡片=gateway 自身服务卡+动态发现容器卡（呈现最大化）
  local lan i hit="" html
  lan=$(hostname -I | awk '{print $1}')
  [ -n "$lan" ] || fail "宿主 LAN IP 未取得"
  for i in $(seq 1 10); do
    code=$(curl -sk -o /dev/null -w '%{http_code}' "https://$lan:8000/" 2>/dev/null || true)
    [ "$code" = "200" ] && break
    sleep 3
  done
  [ "$code" = "200" ] || fail "LAN 视角 https://$lan:8000/ 非 200（got=$code）"
  # 动态发现卡前置：带标签夹具（route-sync 首轮对齐 ≤75s + next-server 重启 ~5s）
  docker network create ai-infra-net >/dev/null 2>&1 || true
  docker rm -f gw-bats-card-fx >/dev/null 2>&1 || true
  docker run -d --name gw-bats-card-fx --network ai-infra-net \
    -l 'ai-infra.service.port=9999' \
    -l 'ai-infra.service.path=/gw-card-svc' \
    -l 'ai-infra.service.name=卡片夹具' \
    ghcr.io/zeek-zhao/ai-infra/devbox-ssh:stable \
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
    html=$(curl -sk "https://$lan:8000/" 2>/dev/null || true)
    if echo "$html" | grep -q '统一质检' && echo "$html" | grep -q '文件浏览' \
       && echo "$html" | grep -q '卡片夹具'; then
      hit=1; break
    fi
    sleep 3
  done
  docker rm -f gw-bats-card-fx >/dev/null 2>&1 || true
  [ -n "$hit" ] || { echo "$html" | grep -oE '(统一质检|文件浏览|卡片夹具)' | sort -u; fail "homepage 卡片未齐（静态卡+动态发现卡）"; }
  echo "$html" | grep -q 'Web 终端' || fail "homepage 缺 Web 终端卡"
}
