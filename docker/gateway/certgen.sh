#!/bin/bash
# docker/gateway/certgen.sh —— 全程 HTTPS（v2.1.0 §7.1）自签证书生成（R-C 修订）
# 用法: certgen.sh <输出目录> [CN] ；产物落部署根不入库（部署态配置不入库，AGENTS 硬约束 7）
# 语义: 局域网 8000 即 HTTPS（自签，局域网首访手动信任）；隧道模式 443 标准证书由隧道终止
set -eu
OUT="${1:?用法: certgen.sh <输出目录> [CN]}"
CN="${2:-ai-infra-gateway}"
mkdir -p "$OUT"

KEY="$OUT/gateway.key"
CRT="$OUT/gateway.crt"

if [ -s "$KEY" ] && [ -s "$CRT" ]; then
  echo "certgen: 证书已在位（跳过）: $CRT"
  exit 0
fi

openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 825 \
  -keyout "$KEY" -out "$CRT" \
  -subj "/CN=${CN}/O=ai-infra" \
  -addext "subjectAltName=DNS:gateway.ai-infra.lan,DNS:localhost,IP:127.0.0.1"

chmod 0600 "$KEY"
chmod 0644 "$CRT"
echo "certgen: 自签证书生成完成（825 天）: $CRT（局域网首访手动信任；隧道 443 由隧道终止标准证书）"
