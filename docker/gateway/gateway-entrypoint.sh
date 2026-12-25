#!/bin/bash
# docker/gateway/gateway-entrypoint.sh —— gateway 容器入口（批 1 缺陷修复：秒退四项）
# 链路：certgen（无证书则自签生成，产物 /etc/gateway/certs）→ Caddyfile
# （无挂载配置则用镜像内烘焙基线）→ selfcheck-daemon 后台 → exec caddy run 前台
# （覆盖 base 的 /bin/sh -c 畸形入口——devbox-dsh 同款前车之鉴）
set -eu

CERT_DIR="${GW_CERT_DIR:-/etc/gateway/certs}"
CADDYFILE="${GW_CADDYFILE:-/etc/caddy/Caddyfile}"

# 1) 证书=部署侧 certgen 产物（ro 挂载使用——certgen 移部署侧执行，容器内
#    openssl 生成移除，消 Read-only file system 与 crypto-config 警告）
if [ ! -s "$CERT_DIR/gateway.crt" ] || [ ! -s "$CERT_DIR/gateway.key" ]; then
  echo "gateway-entrypoint: 证书缺失（部署侧 certgen 产物未挂载）: $CERT_DIR" >&2
  exit 1
fi
export TLS_CERT="$CERT_DIR/gateway.crt"
export TLS_KEY="$CERT_DIR/gateway.key"

# 2) Caddyfile：无挂载配置则落镜像内烘焙基线（F1 端口参数化 GW_HTTPS_PORT 默认
#    8000 对齐 ports.yaml；F2 handle 顺序消 respond 兜底抢占 /selfcheck/*）
HTTPS_PORT="${GW_HTTPS_PORT:-8000}"
if [ ! -s "$CADDYFILE" ]; then
  mkdir -p "$(dirname "$CADDYFILE")"
  cat > "$CADDYFILE" <<CADDY
{
	auto_https off
	admin 127.0.0.1:2019
}

https://:${HTTPS_PORT} {
	tls {env.TLS_CERT} {env.TLS_KEY}
	handle /selfcheck/* {
		reverse_proxy 127.0.0.1:9998
	}
	import /etc/caddy/dynamic/*.caddy
	handle {
		respond "ai-infra gateway"
	}
}

http://:80 {
	handle /selfcheck/* {
		reverse_proxy 127.0.0.1:9998
	}
	handle {
		respond "ai-infra gateway"
	}
}
CADDY
fi

# 3) selfcheck-daemon + route-sync 后台（统一质检中心 R-A；服务路由动态发现 v2）
python3 /opt/ai-infra/selfcheck-daemon.py &
SELFCHECK_PID=$!
python3 /opt/ai-infra/route-sync.py &
ROUTE_SYNC_PID=$!

# 4) caddy 前台（PID 1 语义：常驻）
export GW_HTTPS_PORT="${GW_HTTPS_PORT:-8000}"
echo "gateway-entrypoint: 启动 caddy（$CADDYFILE，HTTPS:$GW_HTTPS_PORT）"
exec caddy run --config "$CADDYFILE" --adapter caddyfile
