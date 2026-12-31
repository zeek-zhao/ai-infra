#!/bin/bash
# net-up.sh —— up 序列（部署编排类）：.env 校验→compose up→容器内三门核备→证书制备→状态表渲染
# 零本地 runtime（产物全入卷）；EASYTIER_CONFIG_FILE 空值拦截（零空挂载——plan.md §4）。
set -euo pipefail
SOL="${1:?用法: net-up.sh <SOL_DIR>}"
ENV_F="$SOL/compose/.env"
CF="$SOL/compose/docker-compose.yml"
[ -f "$ENV_F" ] || { echo "net-up: compose/.env 未渲染——先 make env"; exit 1; }
grep -qE '^EASYTIER_CONFIG_FILE=.+' "$ENV_F" || { echo "net-up: EASYTIER_CONFIG_FILE 空（gateway-net.yaml easytier.config_file）——零空挂载拦截"; exit 1; }
docker compose --env-file "$ENV_F" -f "$CF" up -d gateway-net
sleep 3
echo "[up] 容器内三门核备（逐门如实——恒 exit 0）"
docker exec gateway-net python3 /opt/ai-infra/scripts/prep/network-prep.py
bash "$SOL/scripts/orchestrate/cert-gen.sh" "$SOL" || echo "[up] 证书制备未完成（容器在跑后 make certs 刷新）"
echo "[up] 终态清单:"
docker exec gateway-net python3 /opt/ai-infra/scripts/prep/network-report.py /data/reports/network-status.json
