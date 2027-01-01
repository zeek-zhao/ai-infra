#!/bin/bash
# app-up —— up 序列（双实例参数化）：.env 校验→net 对端在场前置→compose up→容器内种子时序链
# （entrypoint-app.sh 序引导 discover 先起→判据→caddy 后起）→终态清单。
# set -eu；exit rc=非零即失败（零半启动）。
set -euo pipefail
SOL="${1:?用法: app-up.sh <SOL_DIR> [shared|host]}"
INST="${2:-shared}"
case "$INST" in
  shared) CT=gateway-app;      NET_PEER=gateway-net;        ENV_F="$SOL/compose/.env";      PROJ=gateway-app;      EXTRA_F="";;
  host)   CT=gateway-app-host; NET_PEER=gateway-net-host;   ENV_F="$SOL/compose/.env.host"; PROJ=gateway-app-host; EXTRA_F="-f $SOL/compose/compose.host.yml -f $SOL/compose/compose.host-override.yml";;
  *) echo "app-up: 未知实例形态 $INST（shared|host）"; exit 1;;
esac

[ -s "$ENV_F" ] || { echo "app-up: $ENV_F 未渲染——先 make env / make env-host"; exit 1; }
grep -q '^NET_IMAGE=.\+' "$ENV_F" || { echo "app-up: NET_IMAGE 缺失——检查 gateway-app.yaml image 键"; exit 1; }
grep -q '^NET_MODE=.\+' "$ENV_F" || { echo "app-up: NET_MODE 缺失——net_discover.net_mode 必填"; exit 1; }
grep -q '^LAN_PORT=.\+' "$ENV_F" || { echo "app-up: LAN_PORT 缺失"; exit 1; }
grep -q '^DISCOVER_NETWORKS=.\+' "$ENV_F" || { echo "app-up: DISCOVER_NETWORKS 缺失——配置化网络列表必填"; exit 1; }

st=$(docker inspect -f '{{.State.Status}}' "$NET_PEER" 2>/dev/null || echo missing)
[ "$st" = "running" ] || { echo "app-up: net 对端 $NET_PEER 不在运行（$st）——net 侧先在场（net 双栈零触碰口径，本脚本零操作 net）"; exit 1; }

echo "[up:$INST] compose up（project=$PROJ 容器=$CT 消费对端=$NET_PEER）"
# shellcheck disable=SC2086
docker compose -p "$PROJ" --env-file "$ENV_F" -f "$SOL/compose/docker-compose.yml" $EXTRA_F up -d

echo "[up:$INST] 等待容器内种子时序链（entrypoint 序引导——discover 先起→判据→caddy 后起）"
sleep 3
echo "[up:$INST] 终态清单"
docker ps --filter "name=$CT" --format '{{.Names}}  {{.Status}}'
docker exec "$CT" sh -c 'supervisorctl -c /opt/ai-infra/services/discover/supervisord-discover.conf status' 2>/dev/null || echo "  （discover supervisorctl 查询失败——镜像无 supervisorctl 时以日志为准）"
docker exec "$CT" sh -c 'supervisorctl -c /opt/ai-infra/services/caddy/supervisord-caddy.conf status' 2>/dev/null || echo "  （caddy supervisorctl 查询失败——镜像无 supervisorctl 时以日志为准）"
echo "[up:$INST] done"
