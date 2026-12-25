#!/bin/bash
# features/steps/runtime.bash —— 服务路由动态发现（收敛 v2 R①②）运行时步骤
# 依赖：docker 可用（测试容器 sock 挂载）+ gateway:stable/devbox-ssh:stable 镜像在位
# 证书/fixture 经 docker cp 注入（消宿主路径依赖——c2b9 内 dockerd 挂载源需宿主路径）

RUNTIME_NET="ai-infra-net"
RUNTIME_GW="gw-runtime"
RUNTIME_FX="gw-dd-fixture"
RUNTIME_CERTS="/tmp/gw-runtime-certs"


step_given_网关运行时已就绪() {
  docker network create "$RUNTIME_NET" >/dev/null 2>&1 || true
  rm -rf "$RUNTIME_CERTS"
  bash "$CORE_ROOT/docker/gateway/certgen.sh" "$RUNTIME_CERTS" gw.local >/dev/null 2>&1 \
    || fail "certgen 失败（运行时前置）"
  docker rm -f "$RUNTIME_GW" "$RUNTIME_FX" >/dev/null 2>&1 || true
  # 首起（无证书——entrypoint 快速失败属预期），随后 docker cp 注入部署侧产物再 start
  docker run -d --name "$RUNTIME_GW" --network "$RUNTIME_NET" \
    -e GW_HTTPS_PORT=8000 \
    -v /var/run/docker.sock:/var/run/docker.sock:ro \
    ai-infra/gateway:stable >/dev/null || fail "gateway 首起失败"
  sleep 1
  # 首起 exit 后容器已退——exec 不可达属预期（镜像层已预置目录，docker cp 可达）
  docker exec "$RUNTIME_GW" mkdir -p /etc/gateway/certs /etc/caddy/dynamic 2>/dev/null || true
  docker cp "$RUNTIME_CERTS"/. "$RUNTIME_GW":/etc/gateway/certs/ \
    || fail "证书注入失败（docker cp）"
  cat > /tmp/gw-runtime-Caddyfile <<'EOF'
# BEGIN https（ai-infra gateway）
https://:8000 {
	tls /etc/gateway/certs/gateway.crt /etc/gateway/certs/gateway.key
	handle /selfcheck/* {
		reverse_proxy 127.0.0.1:9998
	}
	import /etc/caddy/dynamic/*.caddy
	handle {
		respond "ai-infra gateway"
	}
}
# END https
EOF
  docker cp /tmp/gw-runtime-Caddyfile "$RUNTIME_GW":/etc/caddy/Caddyfile \
    || fail "Caddyfile 注入失败"
  docker start "$RUNTIME_GW" >/dev/null || fail "gateway 二次启动失败"
  sleep 4
  docker inspect "$RUNTIME_GW" --format '{{.State.Running}}' | grep -q true \
    || fail "gateway 运行时容器未常驻"
}


step_when_带标签夹具容器启动() {
  # devbox-ssh 镜像（entrypoint 归一后 gosu dev 执行；python3 内联 serve 全路径 200）
  docker run -d --name "$RUNTIME_FX" --network "$RUNTIME_NET" \
    -e PUID=1001 -e PGID=1001 \
    -l ai-infra.service.port=9999 \
    -l ai-infra.service.path=/svc \
    -l ai-infra.service.name=svc-fixture \
    ai-infra/devbox-ssh:stable \
    python3 -c 'from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"<h1>svc-fixture-ok</h1>")
    def log_message(self, *a):
        pass
HTTPServer(("0.0.0.0", 9999), H).serve_forever()' >/dev/null \
    || fail "带标签夹具启动失败"
}


step_when_等待动态发现巡检() {
  # route-sync 巡检间隔默认 60s——上限 75s 覆盖单轮
  local i
  for i in $(seq 1 15); do
    if docker exec "$RUNTIME_GW" curl -sk https://127.0.0.1:8000/svc/ 2>/dev/null | grep -q svc-fixture-ok; then
      return 0
    fi
    sleep 5
  done
  return 1
}


step_then_路由自动出现且内容反代实测() {
  docker exec "$RUNTIME_GW" curl -sk https://127.0.0.1:8000/svc/ 2>/dev/null \
    | grep -q svc-fixture-ok || fail "≤75s 路由未出现或反代内容不符"
  docker exec "$RUNTIME_GW" grep -qF 'reverse_proxy gw-dd-fixture:9999' \
    /etc/caddy/dynamic/ai-infra-services.caddy \
    || fail "动态 snippet 未含 svc 反代段"
}


step_when_夹具移除() {
  docker rm -f "$RUNTIME_FX" >/dev/null 2>&1 || true
}


step_then_路由消失() {
  local i
  for i in $(seq 1 15); do
    if ! docker exec "$RUNTIME_GW" curl -sk https://127.0.0.1:8000/svc/ 2>/dev/null \
         | grep -q svc-fixture-ok; then
      docker exec "$RUNTIME_GW" grep -qF 'reverse_proxy gw-dd-fixture' \
        /etc/caddy/dynamic/ai-infra-services.caddy 2>/dev/null \
        && { sleep 5; continue; }
      return 0
    fi
    sleep 5
  done
  fail "夹具移除后 /svc/ 路由未消失"
}


step_and_运行时清理() {
  docker rm -f "$RUNTIME_GW" "$RUNTIME_FX" >/dev/null 2>&1 || true
}
