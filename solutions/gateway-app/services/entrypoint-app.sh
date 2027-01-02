#!/bin/sh
# entrypoint-app —— gateway-app 容器入口（种子先行零报错序引导：discover 先起→就绪判据→caddy 后起）
# 判据=名录非空+种子 Caddyfile/discover.caddy 在位+NET 页面 index 在位+caddy validate 过；
# 超时（90s）=拦截报错退出（零空配置启动、零缺文件循环刷屏）——plan.md §3 时序链。
set -eu
APP_DATA="${APP_DATA_DIR:-/mnt/app-data}"
NET_DATA="${NET_DATA_DIR:-/mnt/net-data}"
LOG_DIR="$APP_DATA/logs"
CADDY_DIR="$APP_DATA/caddy"
mkdir -p "$LOG_DIR" "$CADDY_DIR" "$APP_DATA/discover" "$APP_DATA/net-page"

echo "[entrypoint] discover 实例先起（supervisord 独立 socket）"
supervisord -c /opt/ai-infra/services/discover/supervisord-discover.conf

i=0
until [ -s "$APP_DATA/discover/registry.json" ] \
   && [ -s "$CADDY_DIR/Caddyfile" ] \
   && [ -s "$CADDY_DIR/discover.caddy" ] \
   && [ -s "$APP_DATA/net-page/index.html" ]; do
  i=$((i + 1))
  if [ "$i" -gt 90 ]; then
    echo "[entrypoint] 就绪判据超时（90s）——种子时序链失败（查 $LOG_DIR/net-discover.err）"
    tail -n 20 "$LOG_DIR/net-discover.err" 2>/dev/null || true
    exit 1
  fi
  sleep 1
done

echo "[entrypoint] 渲染先行（caddy-render 强制一次——坏产物覆盖+净卷首渲染保障）"
BIND_IF_ET="${BIND_IF_ET:-}" BIND_IF_TS="${BIND_IF_TS:-}" \
python3 /opt/ai-infra/scripts/render/caddy-render.py || echo "[entrypoint] 渲染先行失败（继续旧产物 validate）"

echo "[entrypoint] 种子判据过（$i s）——caddy validate"
/usr/local/bin/caddy validate --config "$CADDY_DIR/Caddyfile" --adapter caddyfile >/dev/null

echo "[entrypoint] caddy 实例后起（supervisord 前台——PID1 语义）"
exec supervisord -n -c /opt/ai-infra/services/caddy/supervisord-caddy.conf
