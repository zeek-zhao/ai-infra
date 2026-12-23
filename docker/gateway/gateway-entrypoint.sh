#!/bin/bash
# docker/gateway/gateway-entrypoint.sh —— gateway 容器入口（批 1 缺陷修复：秒退四项）
# 链路：certgen（无证书则自签生成，产物 /etc/gateway/certs）→ Caddyfile
# （无挂载配置则用镜像内烘焙基线）→ selfcheck-daemon 后台 → exec caddy run 前台
# （覆盖 base 的 /bin/sh -c 畸形入口——devbox-dsh 同款前车之鉴）
set -eu

CERT_DIR="${GW_CERT_DIR:-/etc/gateway/certs}"
CADDYFILE="${GW_CADDYFILE:-/etc/caddy/Caddyfile}"

# 1) certgen：无证书则自签（全程 HTTPS R-C；产物容器内 /etc/gateway/certs）
if [ ! -s "$CERT_DIR/gateway.crt" ] || [ ! -s "$CERT_DIR/gateway.key" ]; then
  /opt/ai-infra/certgen.sh "$CERT_DIR" gateway.ai-infra.lan
fi
export TLS_CERT="$CERT_DIR/gateway.crt"
export TLS_KEY="$CERT_DIR/gateway.key"

# 2) Caddyfile：无挂载配置则落镜像内烘焙基线（全关默认+selfcheck 反代）
if [ ! -s "$CADDYFILE" ]; then
  mkdir -p "$(dirname "$CADDYFILE")"
  cat > "$CADDYFILE" <<'CADDY'
{
	admin off
}

https://:8443 {
	tls {$TLS_CERT} {$TLS_KEY}
	respond "ai-infra gateway"
}

https://:8443/selfcheck/* {
	tls {$TLS_CERT} {$TLS_KEY}
	reverse_proxy 127.0.0.1:9998
}

http://:80 {
	respond "ai-infra gateway"
}

http://:80/selfcheck/* {
	reverse_proxy 127.0.0.1:9998
}
CADDY
fi

# 3) selfcheck-daemon 后台（统一质检中心 R-A；容器内 127.0.0.1:9998）
python3 /opt/ai-infra/selfcheck-daemon.py &
SELFCHECK_PID=$!

# 4) caddy 前台（PID 1 语义：常驻）
echo "gateway-entrypoint: 启动 caddy（$CADDYFILE）"
exec caddy run --config "$CADDYFILE" --adapter caddyfile
