#!/bin/bash
# net-up.sh —— up 序列（部署编排类；双实例参数化——公共片段见 net-common.sh）
# 用法: net-up.sh <SOL_DIR> [shared|host]
set -euox pipefail
SOL="${1:?用法: net-up.sh <SOL_DIR> [shared|host]}"
INST="${2:-shared}"
. "$SOL/scripts/orchestrate/net-common.sh"
net_common_resolve "$INST"
net_common_require_env
docker compose -p "$PROJECT" --env-file "$ENV_F" "${FILES[@]}" up -d gateway-net
sleep 3
# fresh-volume 首启检测（方案③）：卷新建≈容器创建 → 状态重置提示
VOL=gateway-net-data; [ "$INST" = "host" ] && VOL=gateway-net-host-data
vct=$(docker volume inspect "$VOL" --format '{{.CreatedAt}}' 2>/dev/null | cut -d. -f1)
cct=$(docker inspect "$CT" --format '{{.Created}}' 2>/dev/null | cut -d. -f1)
if [ -n "$vct" ] && [ -n "$cct" ]; then
  dv=$(( $(date -d "$cct" +%s) - $(date -d "$vct" +%s) )); ad=${dv#-}
  if [ "$ad" -le 60 ]; then
    echo "[$INST] 卷新建=状态重置：重新 join+新 join IP 为预期（fresh-volume 首启指引）"
  fi
fi
# wait-for-setup（方案①）：setup 产物就绪轮询（≤180s/10s 步进；超时如实继续不阻塞）
echo "[$INST] wait-for-setup（setup 异步落盘轮询 ≤180s）"
ready=0
for i in $(seq 1 18); do
  t_ok=$(docker exec "$CT" sh -c '[ -f /data/reports/tailscale.json ] && echo 1' 2>/dev/null || echo 0)
  e_ok=$(docker exec "$CT" sh -c '[ -f /data/reports/easytier.json ] && echo 1' 2>/dev/null || echo 0)
  if [ "$t_ok" = "1" ] && [ "$e_ok" = "1" ]; then ready=1; echo "[$INST] setup 产物就绪（轮询 $((i*10))s 内）"; break; fi
  sleep 10
done
[ "$ready" = "1" ] || echo "[$INST] 就绪轮询超时（180s）——如实继续（prep 呈现当前实态）"
net_common_prep_report
bash "$SOL/scripts/orchestrate/cert-gen.sh" "$SOL" "$INST" || echo "[$INST] 证书制备未完成（稍后 make certs 刷新）"
echo "[$INST] 终态清单:"
docker exec "$CT" python3 /opt/ai-infra/scripts/prep/network-report.py /data/reports/network-status.json
