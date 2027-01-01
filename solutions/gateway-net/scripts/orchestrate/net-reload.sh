#!/bin/bash
# net-reload.sh —— reload 序列（部署编排类；双实例参数化）：env 重渲染→强制重建→三门核备→状态表
# 用法: net-reload.sh <SOL_DIR> [shared|host]
set -euo pipefail
SOL="${1:?用法: net-reload.sh <SOL_DIR> [shared|host]}"
INST="${2:-shared}"
case "$INST" in
  shared) PROJECT=gateway-net;      CT=gateway-net;      ENV_F="$SOL/compose/.env";      FILES=(-f "$SOL/compose/docker-compose.yml");;
  host)   PROJECT=gateway-net-host; CT=gateway-net-host; ENV_F="$SOL/compose/.env.host"; FILES=(-f "$SOL/compose/docker-compose.yml" -f "$SOL/compose/compose.host.yml" -f "$SOL/compose/compose.host-override.yml");;
  *) echo "net-reload: 未知实例形态 $INST（shared|host）"; exit 1;;
esac
[ -f "$SOL/gateway-net.yaml" ] || { echo "net-reload: gateway-net.yaml 未找到——先 make config"; exit 1; }
python3 "$SOL/scripts/config/env-render.py" "$SOL/gateway-net.yaml" "$ENV_F" "$INST"
grep -qE '^EASYTIER_CONFIG_FILE=.+' "$ENV_F" || { echo "net-reload: EASYTIER_CONFIG_FILE 空——零空挂载拦截"; exit 1; }
docker compose -p "$PROJECT" --env-file "$ENV_F" "${FILES[@]}" up -d --force-recreate gateway-net
sleep 3
echo "[$INST] 容器内三门核备（逐门如实）"
docker exec "$CT" python3 /opt/ai-infra/scripts/prep/network-prep.py
echo "[$INST] 终态清单:"
docker exec "$CT" python3 /opt/ai-infra/scripts/prep/network-report.py /data/reports/network-status.json
