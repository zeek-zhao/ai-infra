#!/bin/bash
# docker/gateway/certgen.sh —— 全程 HTTPS（v2.1.0 §7.1）自签证书生成（R-C 修订）
# 用法: certgen.sh <输出目录> [CN] [SAN_EXTRA ...]
#   SAN_EXTRA：追加 SAN 项（IP:x.x.x.x 或 DNS:xxx 形态，可多个）——四门多 SAN：
#   局域网门（宿主 LAN IP）+EasyTier 门（ET 固定 IP）由 Makefile 传入；
#   Tailscale 门=官方证书（tailscale cert 拉取，不经本脚本）；
#   cloudflared 门=CF 边缘证书（隧道终止，不经本脚本）。
# 语义: 局域网 8000 即 HTTPS（自签，首访手动信任）；默认 SAN=localhost+127.0.0.1
set -eu
OUT="${1:?用法: certgen.sh <输出目录> [CN] [SAN_EXTRA ...]}"
CN="${2:-ai-infra-gateway}"
shift 2 2>/dev/null || true
EXTRA_SAN="$*"

mkdir -p "$OUT"

KEY="$OUT/gateway.key"
CRT="$OUT/gateway.crt"

if [ -s "$KEY" ] && [ -s "$CRT" ]; then
  echo "certgen: 证书已在位（跳过）: $CRT"
  exit 0
fi

SAN="DNS:localhost,IP:127.0.0.1"
for item in $EXTRA_SAN; do
  SAN="$SAN,$item"
done

openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 825 \
  -keyout "$KEY" -out "$CRT" \
  -subj "/CN=${CN}/O=ai-infra" \
  -addext "subjectAltName=${SAN}"

chmod 0600 "$KEY"
chmod 0644 "$CRT"
echo "certgen: 自签证书生成完成（825 天）: $CRT（SAN=${SAN}；首访手动信任；隧道 443 由隧道终止标准证书）"
