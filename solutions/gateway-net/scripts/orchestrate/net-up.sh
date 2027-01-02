#!/bin/bash
# net-up.sh —— up 序列（部署编排类；双实例参数化——公共片段见 net-common.sh）
# 用法: net-up.sh <SOL_DIR> [shared|host]
set -euo pipefail
SOL="${1:?用法: net-up.sh <SOL_DIR> [shared|host]}"
INST="${2:-shared}"
. "$SOL/scripts/orchestrate/net-common.sh"
net_common_resolve "$INST"
net_common_require_env
docker compose -p "$PROJECT" --env-file "$ENV_F" "${FILES[@]}" up -d gateway-net
sleep 3
net_common_prep_report
bash "$SOL/scripts/orchestrate/cert-gen.sh" "$SOL" "$INST" || echo "[$INST] 证书制备未完成（稍后 make certs 刷新）"
echo "[$INST] 终态清单:"
docker exec "$CT" python3 /opt/ai-infra/scripts/prep/network-report.py /data/reports/network-status.json
