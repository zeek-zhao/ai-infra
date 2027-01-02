#!/bin/bash
# net-reload.sh —— reload 序列（部署编排类；双实例参数化——公共片段见 net-common.sh）
# 用法: net-reload.sh <SOL_DIR> [shared|host]
set -euo pipefail
SOL="${1:?用法: net-reload.sh <SOL_DIR> [shared|host]}"
INST="${2:-shared}"
. "$SOL/scripts/orchestrate/net-common.sh"
net_common_resolve "$INST"
[ -f "$SOL/gateway-net.yaml" ] || { echo "net-reload: gateway-net.yaml 未找到——先 make config"; exit 1; }
python3 "$SOL/scripts/config/env-render.py" "$SOL/gateway-net.yaml" "$ENV_F" "$INST"
net_common_require_env
docker compose -p "$PROJECT" --env-file "$ENV_F" "${FILES[@]}" up -d --force-recreate gateway-net
sleep 3
net_common_prep_report
echo "[$INST] 终态清单:"
docker exec "$CT" python3 /opt/ai-infra/scripts/prep/network-report.py /data/reports/network-status.json
