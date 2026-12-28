#!/bin/bash
# docker/gateway/gateway-entrypoint.sh —— gateway 容器入口（批 1 缺陷修复：秒退四项）
# 链路：证书检查（部署侧 certgen 产物 ro 挂载）→ Caddyfile
# （无挂载配置则用镜像内烘焙基线）→ selfcheck-reporter/route-sync/mdns 后台 →
# supervisor 归一编排（镜像 CI 层）或 exec caddy run 前台（兜底链）
set -eu

# v4 日志统一落盘（output/logs 挂载 /var/log/gateway；质检中心 /logs/ 查看）
mkdir -p /var/log/gateway
exec > >(tee -a /var/log/gateway/entrypoint.log) 2>&1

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

# 2) Caddyfile：无挂载配置则落镜像内烘焙基线（GW_HTTPS_PORT 默认 443=v3 容器内
#    统一 HTTPS 入口；/selfcheck=报告目录 file_server 直出——零端口 reporter）
HTTPS_PORT="${GW_HTTPS_PORT:-443}"
if [ ! -s "$CADDYFILE" ]; then
  mkdir -p "$(dirname "$CADDYFILE")" /etc/caddy/services /etc/caddy/dynamic
  cat > "$CADDYFILE" <<CADDY
{
	auto_https off
	admin 127.0.0.1:2019
}

https://:${HTTPS_PORT} {
	tls {env.TLS_CERT} {env.TLS_KEY}
	handle_path /selfcheck/* {
		root * /opt/ai-infra/reports/selfcheck
		file_server browse
	}
	import /etc/caddy/services/*.caddy
	import /etc/caddy/dynamic/*.caddy
	handle {
		respond "ai-infra gateway"
	}
}

http://:80 {
	handle_path /selfcheck/* {
		root * /opt/ai-infra/reports/selfcheck
		file_server browse
	}
	handle {
		respond "ai-infra gateway"
	}
}
CADDY
fi

# 3) homepage in-gateway（D20 默认启用）：standalone node 后台常驻（容器内
#    127.0.0.1:3000；经 caddy 反代——任意 Host 经 header_up 归一进 UI）
#    GATEWAY_HOMEPAGE=false 显式关闭；产物缺失仅告警不阻断（caddy/自检仍可用）
HOMEPAGE_DIR=/opt/homepage
GW_SITE="${SITE_DOMAIN:-gateway.lan}"
GW_HP="${GW_HTTPS_PORT:-443}"
export HOMEPAGE_ALLOWED_HOSTS="home.${GW_SITE}:${GW_HP},home.${GW_SITE},localhost:${GW_HP},localhost,127.0.0.1:${GW_HP},127.0.0.1"
if [ "${GATEWAY_HOMEPAGE:-${HOMEPAGE_ENABLED_DEFAULT:-true}}" != "false" ] \
   && [ -f "$HOMEPAGE_DIR/server.js" ]; then
  echo "gateway-entrypoint: 启动 homepage（容器内 3000；caddy 反代）"
  # 看护循环（homepage 进程名 next-server；route-sync 卡片变更会 SIGTERM 触发
  # 重启换卡——无热重载实证；supervisor 路径由 autorestart 承担同语义）
  ( while true; do
      if ! pgrep -f 'next-serv[e]r' >/dev/null 2>&1; then
        PORT=3000 HOSTNAME=0.0.0.0 NODE_ENV=production \
          node "$HOMEPAGE_DIR/server.js" >> /var/log/gateway/homepage.log 2>&1 &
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
          python3 /opt/ai-infra/scripts/mdns-announce.py gw-mdns-child >> /var/log/gateway/mdns-announce.log 2>&1 &
        fi
        sleep 10
      done ) &
  else
    echo "gateway-entrypoint: zeroconf 不可得——mDNS 广播跳过（镜像 pip 层待 CI）"
  fi
fi

# 4.7) v4 多门组件接线（引用键存在才触发——凭据经部署编排宿主解引用 env 传导；
#      tailscale=按名流程（下线→查→删→建→IPv4）；easytier=静态 IP 核验启动
#      （dhcp=false 直接用；未配=报告+问需求方目标 IP）；cloudflared=API 程序化
#      （tunnel 创建/获取 token/DNS CNAME——出站连接零入站端口））
if [ "${TS_AUTHKEY:-}" != "" ] && [ "${TS_API_KEY:-}" != "" ]; then
  echo "gateway-entrypoint: Tailscale 按名流程触发（TS_NAME=${TS_NAME:-gateway}）"
  python3 /opt/ai-infra/scripts/tailscale-setup.py >> /var/log/gateway/tailscale-setup.log 2>&1 &
fi
if [ -f /etc/easytier/config.toml ]; then
  echo "gateway-entrypoint: EasyTier 静态 IP 核验触发（dhcp=false 直接用；未配=报告）"
  python3 /opt/ai-infra/scripts/easytier-setup.py >> /var/log/gateway/easytier-setup.log 2>&1 &
fi
if [ "${CF_HOSTNAME:-}" != "" ] && [ "${CF_API_TOKEN:-}${CF_KEY:-}" != "" ]; then
  echo "gateway-entrypoint: cloudflared API 程序化配置触发（tunnel/DNS CNAME）"
  python3 /opt/ai-infra/scripts/cloudflared-setup.py >> /var/log/gateway/cloudflared-setup.log 2>&1 &
fi

# 4) selfcheck-reporter（零端口周期质检→报告目录；v3 替代 9998 监听 daemon）
#    + route-sync 后台（服务路由动态发现；静态/动态双轨之动态轨）
python3 /opt/ai-infra/scripts/selfcheck-reporter.py >> /var/log/gateway/selfcheck-reporter.log 2>&1 &
SELFCHECK_PID=$!
python3 /opt/ai-infra/scripts/route-sync.py >> /var/log/gateway/route-sync.log 2>&1 &
ROUTE_SYNC_PID=$!

# 4.6) vpn-reporter（VPN 管理页生成；vpn 组件启用集非空才启动——关闭=零呈现/
#      零进程；qrcode 缺失仅提示——镜像 pip 层待 CI；PYTHONPATH=兜底解包目录）
if [ "${GATEWAY_VPN:-none}" != "none" ] || [ "${GATEWAY_TAILSCALE:-false}" = true ]    || [ "${GATEWAY_EASYTIER:-false}" = true ] || [ "${GATEWAY_CLOUDFLARED:-false}" = true ]; then
  if python3 -c 'import qrcode' >/dev/null 2>&1; then
    echo "gateway-entrypoint: 启动 vpn-reporter（/vpn/ 管理页生成）"
    PYTHONPATH=/opt/ai-infra/pylibs python3 /opt/ai-infra/scripts/vpn-reporter.py       >> /var/log/gateway/vpn-reporter.log 2>&1 &
  else
    echo "gateway-entrypoint: qrcode 缺失——vpn-reporter 跳过（镜像 pip 层待 CI）"
  fi
fi

# 5) supervisor 归一编排优先（镜像 CI 层含 supervisor 后生效——五程序：
#    caddy/homepage/selfcheck-reporter/route-sync/mdns-announce，失败自动重启）；
#    现役镜像（只拉不编）回退 bash 兜底链（上方已起各进程 + exec caddy 前台）
if command -v supervisord >/dev/null 2>&1 && [ -f /opt/ai-infra/supervisord-gw.conf ]; then
  echo "gateway-entrypoint: supervisor 编排（五程序归一）"
  exec supervisord -c /opt/ai-infra/supervisord-gw.conf
fi

# 6) caddy 前台（PID 1 语义：常驻）
export GW_HTTPS_PORT="${GW_HTTPS_PORT:-443}"
echo "gateway-entrypoint: 启动 caddy（$CADDYFILE，HTTPS:$GW_HTTPS_PORT）"
exec caddy run --config "$CADDYFILE" --adapter caddyfile
