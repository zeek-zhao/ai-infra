#!/bin/bash
# net-up.sh —— up 序列（部署编排类；双实例参数化）
#   shared → project gateway-net      / 容器 gateway-net      / env compose/.env
#   host   → project gateway-net-host / 容器 gateway-net-host / env compose/.env.host（+host 双叠加层）
# 用法: net-up.sh <SOL_DIR> [shared|host]
set -euo pipefail
SOL="${1:?用法: net-up.sh <SOL_DIR> [shared|host]}"
INST="${2:-shared}"
case "$INST" in
  shared) PROJECT=gateway-net;      CT=gateway-net;      ENV_F="$SOL/compose/.env";      FILES=(-f "$SOL/compose/docker-compose.yml");;
  host)   PROJECT=gateway-net-host; CT=gateway-net-host; ENV_F="$SOL/compose/.env.host"; FILES=(-f "$SOL/compose/docker-compose.yml" -f "$SOL/compose/compose.host.yml" -f "$SOL/compose/compose.host-override.yml");;
  *) echo "net-up: 未知实例形态 $INST（shared|host）"; exit 1;;
esac
[ -f "$ENV_F" ] || { echo "net-up: $ENV_F 未渲染——先 make env / make env-host"; exit 1; }
grep -qE '^EASYTIER_CONFIG_FILE=.+' "$ENV_F" || { echo "net-up: EASYTIER_CONFIG_FILE 空——零空挂载拦截"; exit 1; }
docker compose -p "$PROJECT" --env-file "$ENV_F" "${FILES[@]}" up -d gateway-net
sleep 3
echo "[$INST] 容器内三门核备（逐门如实——恒 exit 0）"
docker exec "$CT" python3 /opt/ai-infra/scripts/prep/network-prep.py
bash "$SOL/scripts/orchestrate/cert-gen.sh" "$SOL" "$INST" || echo "[$INST] 证书制备未完成（稍后 make certs 刷新）"
echo "[$INST] 终态清单:"
docker exec "$CT" python3 /opt/ai-infra/scripts/prep/network-report.py /data/reports/network-status.json
