#!/bin/bash
# cert-gen.sh —— 证书制备（部署编排类；SAN 按 toml 匹配值——toml 驱动零写死）
# 产物 → 卷内 /data/certs 子路径（零本地 runtime）；容器内 openssl 一次性生成。
# 用法: cert-gen.sh <SOL_DIR>；前置: make env + 容器在跑（make up）。
set -euo pipefail
SOL="${1:?用法: cert-gen.sh <SOL_DIR>}"
ENV_F="$SOL/compose/.env"
[ -f "$ENV_F" ] || { echo "cert-gen: compose/.env 未渲染——先 make env"; exit 1; }
ET_TOML="$(grep -E '^EASYTIER_CONFIG_FILE=' "$ENV_F" | head -1 | cut -d= -f2-)"
ET_IP=""
if [ -n "$ET_TOML" ] && [ -f "$ET_TOML" ]; then
  ET_IP="$(grep -m1 -E '^[[:space:]]*ipv4[[:space:]]*=' "$ET_TOML" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' || true)"
  echo "[certs] ET toml 匹配 SAN IP=$ET_IP（$ET_TOML）"
else
  echo "[certs] toml 未配/不存在——仅 LAN SAN（ET 门证书待 config_file 就绪后 make certs 刷新）"
fi
LAN_IP="$(hostname -I | cut -d' ' -f1)"
SAN="DNS:gateway-net.lan,IP:${LAN_IP}"
[ -n "$ET_IP" ] && SAN="${SAN},IP:${ET_IP}"
docker exec gateway-net /bin/sh -c "mkdir -p /data/certs && openssl req -x509 -newkey rsa:2048 -nodes -keyout /data/certs/gateway-net.key -out /data/certs/gateway-net.crt -days 825 -subj /CN=gateway-net.lan -addext 'subjectAltName=${SAN}' 2>/dev/null && openssl x509 -in /data/certs/gateway-net.crt -noout -enddate"
echo "[certs] gateway-net 证书已落卷 /data/certs（SAN: ${SAN}）"
