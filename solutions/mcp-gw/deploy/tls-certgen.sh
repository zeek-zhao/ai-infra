#!/bin/sh
# solutions/mcp-gw/deploy/tls-certgen.sh —— mcp-gw 443 TLS 自签证书生成（需求方拍板 v3；round-19 扩展 SAN）
# 用法: tls-certgen.sh <输出目录> [CN] [额外SAN]（额外SAN 形态="IP:10.22.67.214"，多个逗号分隔；
#       round-19 需求方拍板 A：渲染期注入部署 LAN IP——IP 访问 hostname 匹配）
# 产物: <输出目录>/mcp-gw.crt + mcp-gw.key（SAN=CN 域名/localhost/127.0.0.1+额外SAN）
#       curl -k 直连可用；受信后（导入信任）无需 -k
set -eu
OUT="${1:?用法: tls-certgen.sh <输出目录> [CN] [额外SAN]}"
CN="${2:-mcp-gw.ai-infra.lan}"
EXTRA="${3:-}"
mkdir -p "$OUT"
CRT="$OUT/mcp-gw.crt"
KEY="$OUT/mcp-gw.key"
SAN="DNS:${CN},DNS:localhost,IP:127.0.0.1"
[ -n "$EXTRA" ] && SAN="${SAN},${EXTRA}"
if [ -s "$CRT" ] && [ -s "$KEY" ]; then
  echo "tls-certgen: 证书已在位（跳过）: $CRT（round-19：SAN/部署形态变化时删除旧证书重建）"
  exit 0
fi
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 825 \
  -keyout "$KEY" -out "$CRT" \
  -subj "/CN=${CN}/O=ai-infra" \
  -addext "subjectAltName=${SAN}"
chmod 0644 "$KEY"
chmod 0644 "$CRT"
echo "tls-certgen: 自签证书生成完成（825 天）: $CRT（SAN=${SAN}；curl -k 自签信任形态；导出信任后免 -k；key 0644=容器归一用户可读——自签本地链）"
