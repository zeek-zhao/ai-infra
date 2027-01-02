#!/bin/bash
# gateway-net-check —— 总检（检测汇总类）：容器态+LAN 门（报告页自服务）+两探针+证书 → 加总汇总
# 用法: gateway-net-check.sh [SOL_DIR]；各探针 rc=其 FAIL 数；总检 rc=总 FAIL。
# 容器名默认 gateway-net（生产口径）；NET_CT_NAME 可覆写（隔离自测注入）。
# 汇总行同步落卷内 /data/logs/check-report.txt（零本地 runtime）。三门形态=LAN/TS/ET。
set -u
SOL="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
CT="${NET_CT_NAME:-gateway-net}"
PORT="${REPORT_PORT:-80}"
pass=0; fail=0
ok(){ echo "  ✓ $1"; pass=$((pass+1)); }
bad(){ echo "  ✗ $1 — $2"; fail=$((fail+1)); }
echo "── gateway-net 总检报告（$(date '+%F %T')；容器=$CT）──"
echo "[容器]"
st=$(docker inspect -f '{{.State.Status}}' "$CT" 2>/dev/null || echo missing)
[ "$st" = "running" ] && ok "容器 $CT running" || bad "容器 $CT" "$st"
echo "[三门探针（LAN/TS/ET）]"
lan=$(docker exec "$CT" sh -c "python3 -c \"import urllib.request,os;print(urllib.request.urlopen('http://127.0.0.1:'+os.environ.get('REPORT_PORT','80')+'/',timeout=5).status)\"" 2>/dev/null || echo 0)
[ "$lan" = "200" ] && ok "LAN 门（报告页自服务）=200" || bad "LAN 门（报告页）" "code=$lan"
probe(){
  svc="$1" script="$2"
  out=$(docker exec "$CT" bash "/opt/ai-infra/services/$svc/$script" 2>&1) && rc=0 || rc=$?
  echo "$out" | sed 's/^/    /'
  if [ "$rc" -eq 0 ]; then ok "$svc 探针（$script）全绿"; else bad "$svc 探针（$script）" "FAIL=$rc（逐项见上）"; fi
}
probe tailscale ts-check.sh
probe easytier easytier-check.sh
echo "[证书（卷内子路径）]"
for c in /data/certs-ts/ts.crt /data/certs/gateway-net.crt; do
  d=$(docker exec "$CT" openssl x509 -in "$c" -noout -enddate 2>/dev/null | cut -d= -f2 || true)
  [ -n "$d" ] && ok "$c → $d" || bad "证书 $c" "未在位（setup/certs 制备后刷新）"
done
echo "── 汇总: $pass PASS / $fail FAIL ──"
if [ "$st" = "running" ]; then
  echo "gateway-net-check: 总检 $pass PASS / $fail FAIL（$(date '+%F %T'))" | docker exec -i "$CT" /bin/sh -c 'mkdir -p /data/logs && cat >> /data/logs/check-report.txt' || true
fi
exit $fail
