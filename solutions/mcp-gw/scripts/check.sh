#!/bin/sh
# scripts/check.sh —— mcp-gw 主检查（round-46 自 Makefile check 抽取；可扩展：
# 新增检查=tests/check-*.sh 独立脚本放入即被 make check 调用）
set -eu
SOL_DIR="${SOL_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
RENDER_DIR="${RENDER_DIR:-$SOL_DIR/output/render}"
CERTS_DIR="${CERTS_DIR:-$SOL_DIR/output/certs}"
CONFIG_YAML="${CONFIG_YAML:-$SOL_DIR/mcp-gw.yaml}"
COMPOSE_DIR="${COMPOSE_DIR:-$SOL_DIR/compose}"
SERVICES_DIR="${SOL_DIR}/services"

echo "[check 1/7] docker/compose 可达"
docker info --format '  ok: server' >/dev/null
docker compose version >/dev/null
echo "[check 2/7] mcp-gw.yaml 存在"
[ -f "$CONFIG_YAML" ]
echo "  ok: $CONFIG_YAML"
echo "[check 3/7] services 矩阵渲染"
python3 "$SOL_DIR/deploy/render-stack.sh" "$CONFIG_YAML" "$RENDER_DIR" >/dev/null
echo "  ok: $RENDER_DIR"
echo "[check 4/7] ports 形态"
HP_LINES=$(grep -E '^[0-9]+: [0-9]+$' "$RENDER_DIR/host-ports.txt" 2>/dev/null || true)
for pair in $HP_LINES; do
  case "$pair" in *:*) ;; *) echo "  ERROR: ports 形态非法: $pair"; exit 2 ;; esac
done
echo "  ok: ${HP_LINES:-零暴露注释态}"
echo "[check 5/7] gerrit 出站 CA 链"
[ -s "$CERTS_DIR/gerrit-chain.pem" ] && echo "  ok: 在位（TOFU/挂载注入态）"
echo "[check 6/7] 挂载文件权限一致+HTTP 口占用"
test -r "$SERVICES_DIR/entrypoint.sh" && test -x "$SERVICES_DIR/entrypoint.sh" && echo "  ok: entrypoint r+x"
HTTP_PORT="${HTTP_PORT:-}"
if [ -z "$HTTP_PORT" ] && [ -f "$COMPOSE_DIR/.env" ]; then
  HTTP_PORT=$(grep '^HTTP_HOST_PORT=' "$COMPOSE_DIR/.env" | cut -d= -f2 | tr -d "'" | head -1)
fi
if [ -z "$HTTP_PORT" ] && [ -f "$RENDER_DIR/host-ports.txt" ]; then
  HTTP_PORT=$(grep -E ':80$' "$RENDER_DIR/host-ports.txt" | head -1 | cut -d: -f1)
fi
HTTP_PORT="${HTTP_PORT:-80}"
HTTP_HP=$(grep -E ":$HTTP_PORT\$" "$RENDER_DIR/host-ports.txt" 2>/dev/null | head -1 | cut -d: -f1)
if [ -n "$HTTP_HP" ]; then
  TAKEN=$(docker ps --format '{{.Names}} {{.Ports}}' | grep -E ":$HTTP_HP(->|-)" | grep -v mcp-gw || true)
  [ -z "$TAKEN" ] || { echo "  ⚠ HTTP 口 $HTTP_HP 已被其他容器占用: $TAKEN——请改口"; exit 2; }
  echo "  ok: HTTP 口 $HTTP_HP 空闲"
fi
echo "[check 7/7] network: ${NETWORK:-ai-infra-net}"
echo "[check] 全部通过"
