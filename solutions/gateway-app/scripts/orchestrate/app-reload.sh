#!/bin/bash
# app-reload —— reload 序列（双实例参数化）：env 重渲染（单源 gateway-app.yaml）→ compose 强制重建
# （容器内种子时序链随重建重走——渲染产物恒最新，零陈旧配置消费）。零操作 net 对端。
set -euo pipefail
SOL="${1:?用法: app-reload.sh <SOL_DIR> [shared|host]}"
INST="${2:-shared}"
case "$INST" in
  shared) CT=gateway-app;      ENV_F="$SOL/compose/.env";      PROJ=gateway-app;      EXTRA_F="";;
  host)   CT=gateway-app-host; ENV_F="$SOL/compose/.env.host"; PROJ=gateway-app-host; EXTRA_F="-f $SOL/compose/compose.host.yml -f $SOL/compose/compose.host-override.yml";;
  *) echo "app-reload: 未知实例形态 $INST（shared|host）"; exit 1;;
esac
YAML_F="$SOL/gateway-app.yaml"
[ -s "$YAML_F" ] || { echo "app-reload: $YAML_F 未在位——先 make config"; exit 1; }

echo "[reload:$INST] env 重渲染（单源模板——零手工编辑）"
python3 "$SOL/scripts/config/env-render.py" "$YAML_F" "$ENV_F" "$INST"

echo "[reload:$INST] compose 强制重建（project=$PROJ）"
# shellcheck disable=SC2086
docker compose -p "$PROJ" --env-file "$ENV_F" -f "$SOL/compose/docker-compose.yml" $EXTRA_F up -d --force-recreate
sleep 3
echo "[reload:$INST] 终态清单"
docker ps --filter "name=$CT" --format '{{.Names}}  {{.Status}}'
echo "[reload:$INST] done"
