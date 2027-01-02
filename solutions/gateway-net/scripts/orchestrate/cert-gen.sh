#!/bin/bash
# cert-gen.sh —— 证书制备（部署编排类；SAN 按 toml 匹配值——toml 驱动零写死）
# 双实例参数化：shared→.env/gateway-net / host→.env.host/gateway-net-host（SAN 取各自 toml ipv4）
# 产物 → 卷内 /data/certs 子路径（零本地 runtime）；容器内 openssl 一次性生成。
# 用法: cert-gen.sh <SOL_DIR> [shared|host]
set -euo pipefail
SOL="${1:?用法: cert-gen.sh <SOL_DIR> [shared|host]}"
INST="${2:-shared}"
case "$INST" in
  shared) CT=gateway-net;      ENV_F="$SOL/compose/.env";;
  host)   CT=gateway-net-host; ENV_F="$SOL/compose/.env.host";;
  *) echo "cert-gen: 未知实例形态 $INST（shared|host）"; exit 1;;
esac
[ -f "$ENV_F" ] || { echo "cert-gen: $ENV_F 未渲染——先 make env / make env-host"; exit 1; }
ET_TOML="$(grep -E '^EASYTIER_CONFIG_FILE=' "$ENV_F" | head -1 | cut -d= -f2-)"
ET_IP=""
if [ -n "$ET_TOML" ] && [ -f "$ET_TOML" ]; then
  ET_IP="$(sed -nE 's/^[[:space:]]*ipv4[[:space:]]*=[[:space:]]*"?([0-9]{1,3}(\.[0-9]{1,3}){3}).*$/\1/p' "$ET_TOML" 2>/dev/null | head -1 || true)"
  echo "[certs:$INST] ET toml 匹配 SAN IP=$ET_IP（$ET_TOML）"
else
  echo "[certs:$INST] toml 未配/不存在——仅 LAN SAN（ET 门证书待派生 toml 就绪后刷新）"
fi
LAN_IP="$(hostname -I | cut -d' ' -f1)"
SAN="DNS:gateway-net.lan,IP:${LAN_IP}"
[ -n "$ET_IP" ] && SAN="${SAN},IP:${ET_IP}"
docker exec "$CT" /bin/sh -c "mkdir -p /data/certs && openssl req -x509 -newkey rsa:2048 -nodes -keyout /data/certs/gateway-net.key -out /data/certs/gateway-net.crt -days 825 -subj /CN=gateway-net.lan -addext 'subjectAltName=${SAN}' 2>/dev/null && openssl x509 -in /data/certs/gateway-net.crt -noout -enddate"
echo "[certs:$INST] gateway-net 证书已落卷 $CT:/data/certs（SAN: ${SAN}）"
