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

# 3) homepage in-gateway（D20 默认启用）：standalone node 后台常驻（容器内
#    127.0.0.1:3000；经 caddy home.<域名> 反代——homepage 链路打通本步）
#    GATEWAY_HOMEPAGE=false 显式关闭；产物缺失仅告警不阻断（caddy/自检仍可用）
HOMEPAGE_DIR=/opt/homepage
GW_SITE="${SITE_DOMAIN:-gateway.lan}"
GW_HP="${GW_HTTPS_PORT:-8000}"
export HOMEPAGE_ALLOWED_HOSTS="home.${GW_SITE}:${GW_HP},home.${GW_SITE},localhost:${GW_HP},localhost,127.0.0.1:${GW_HP},127.0.0.1"
if [ "${GATEWAY_HOMEPAGE:-${HOMEPAGE_ENABLED_DEFAULT:-true}}" != "false" ] \
   && [ -f "$HOMEPAGE_DIR/server.js" ]; then
  echo "gateway-entrypoint: 启动 homepage（容器内 3000；caddy home.<域名> 反代）"
  # 看护循环（homepage 进程名 next-server；route-sync 卡片变更会 SIGTERM 触发
  # 重启换卡——无热重载实证；supervisor 路径由 autorestart 承担同语义）
  ( while true; do
      if ! pgrep -f 'next-serv[e]r' >/dev/null 2>&1; then
        PORT=3000 HOSTNAME=0.0.0.0 NODE_ENV=production \
          node "$HOMEPAGE_DIR/server.js" >> /var/log/homepage.log 2>&1 &
      fi
      sleep 10
    done ) &
else
  echo "gateway-entrypoint: homepage 关闭（GATEWAY_HOMEPAGE=false 或产物缺失）"
fi

# 3.5) mDNS 广播器（gateway.local → 容器 IP；宿主零配置——nsswitch mdns4_minimal
#      + avahi 在位即解析。GATEWAY_MDNS=false 关闭；zeroconf 缺失仅提示不阻断
#      ——镜像 pip 层待 CI 重建生效）
if [ "${GATEWAY_MDNS:-true}" != "false" ]; then
  if python3 -c 'import zeroconf' >/dev/null 2>&1; then
    echo "gateway-entrypoint: 启动 mdns-announce（gateway.local → 容器 IP）"
    # gw-mdns-child=唯一 argv 标记（pgrep 只认子进程——看护串自身含同路径会自匹配）
    ( while true; do
        if ! pgrep -f 'gw-mdns-chil[d]' >/dev/null 2>&1; then
          python3 /opt/ai-infra/mdns-announce.py gw-mdns-child >> /var/log/mdns-announce.log 2>&1 &
        fi
        sleep 10
      done ) &
  else
    echo "gateway-entrypoint: zeroconf 不可得——mDNS 广播跳过（镜像 pip 层待 CI）"
  fi
fi

# 4) selfcheck-daemon + route-sync 后台（统一质检中心 R-A；服务路由动态发现 v2）
python3 /opt/ai-infra/selfcheck-daemon.py &
SELFCHECK_PID=$!
python3 /opt/ai-infra/route-sync.py &
ROUTE_SYNC_PID=$!

# 5) supervisor 归一编排优先（镜像 CI 层含 supervisor 后生效——五程序：
#    caddy/homepage/selfcheck/route-sync/mdns-announce，mdns 失败自动重启）；
#    现役镜像（只拉不编）回退 bash 兜底链（上方已起各进程 + exec caddy 前台）
if command -v supervisord >/dev/null 2>&1 && [ -f /opt/ai-infra/supervisord-gw.conf ]; then
  echo "gateway-entrypoint: supervisor 编排（五程序归一）"
  exec supervisord -c /opt/ai-infra/supervisord-gw.conf
fi

# 6) caddy 前台（PID 1 语义：常驻）
export GW_HTTPS_PORT="${GW_HTTPS_PORT:-8000}"
echo "gateway-entrypoint: 启动 caddy（$CADDYFILE，HTTPS:$GW_HTTPS_PORT）"
exec caddy run --config "$CADDYFILE" --adapter caddyfile
