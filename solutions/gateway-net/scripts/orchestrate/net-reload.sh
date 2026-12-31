#!/bin/bash
# net-reload.sh —— reload 序列（部署编排类）：env 重渲染→compose 强制重建→三门核备→状态表渲染
# 凭据/配置改后热生效（零文件改写切换——host 形态另以 -f compose.host.yml 叠加）。
set -euo pipefail
SOL="${1:?用法: net-reload.sh <SOL_DIR>}"
ENV_F="$SOL/compose/.env"
CF="$SOL/compose/docker-compose.yml"
[ -f "$SOL/gateway-net.yaml" ] || { echo "net-reload: gateway-net.yaml 未找到——先 make config"; exit 1; }
python3 "$SOL/scripts/config/env-render.py" "$SOL/gateway-net.yaml" "$ENV_F"
grep -qE '^EASYTIER_CONFIG_FILE=.+' "$ENV_F" || { echo "net-reload: EASYTIER_CONFIG_FILE 空——零空挂载拦截"; exit 1; }
docker compose --env-file "$ENV_F" -f "$CF" up -d --force-recreate gateway-net
sleep 3
echo "[reload] 容器内三门核备（逐门如实）"
docker exec gateway-net python3 /opt/ai-infra/scripts/prep/network-prep.py
echo "[reload] 终态清单:"
docker exec gateway-net python3 /opt/ai-infra/scripts/prep/network-report.py /data/reports/network-status.json
