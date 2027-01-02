#!/bin/bash
# gateway-app-check —— 总检（检测汇总类）：容器态+双服务探针（per 服务脚本容器内执行）+卷消费态 → 加总汇总
# 容器名默认 gateway-app（A 实例生产口径）；NET_CT_NAME 可覆写（check-host=B 实例同脚本——同款 net）。
# 汇总行同步落卷内 logs/check-report.txt（零本地 runtime）。exit rc=总 FAIL。
set -u
SOL="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
CT="${NET_CT_NAME:-gateway-app}"
pass=0; fail=0
ok(){ echo "  ✓ $1"; pass=$((pass+1)); }
bad(){ echo "  ✗ $1 — $2"; fail=$((fail+1)); }

echo "── gateway-app 总检报告（$(date '+%F %T')；容器=$CT）──"

echo "[容器]"
st=$(docker inspect -f '{{.State.Status}}' "$CT" 2>/dev/null || echo missing)
[ "$st" = "running" ] && ok "容器 $CT running" || bad "容器 $CT" "$st"

echo "[caddy 探针（三门 serving+/net 页面——容器内执行）]"
out=$(docker exec "$CT" bash "/opt/ai-infra/services/caddy/caddy-check.sh" 2>&1) && rc=0 || rc=$?
echo "$out" | sed 's/^/    /'
[ "$rc" -eq 0 ] && ok "caddy 探针全绿" || bad "caddy 探针" "FAIL=$rc（逐项见上）"

echo "[discover 探针（名录/页面新鲜度+sock 可达——容器内执行）]"
out=$(docker exec "$CT" bash "/opt/ai-infra/services/discover/discover-check.sh" 2>&1) && rc=0 || rc=$?
echo "$out" | sed 's/^/    /'
[ "$rc" -eq 0 ] && ok "discover 探针全绿" || bad "discover 探针" "FAIL=$rc（逐项见上）"

echo "[卷消费态（net 产出只读在场）]"
for f in /mnt/net-data/reports/network-status.json /mnt/net-data/certs/gateway-net.crt; do
  if docker exec "$CT" sh -c "[ -s '$f' ]" 2>/dev/null; then ok "消费项在场 $f"; else bad "消费项 $f" "未在位（net 侧产出缺失）"; fi
done
if docker exec "$CT" sh -c "[ -s /mnt/net-data/certs-ts/ts.crt ]" 2>/dev/null; then
  ok "certs-ts 在位（TS 官方证书）"
else
  echo "  ⚠ certs-ts 未在位（条件产物——A 实例实态口径，TS 门降级门证书；不计 FAIL）"
fi

echo "── 汇总: $pass PASS / $fail FAIL ──"
if [ "$st" = "running" ]; then
  echo "gateway-app-check: 总检 $pass PASS / $fail FAIL（$(date '+%F %T')；容器=$CT）" \
    | docker exec -i "$CT" /bin/sh -c 'mkdir -p /mnt/app-data/logs && cat >> /mnt/app-data/logs/check-report.txt' || true
fi
exit "$fail"
