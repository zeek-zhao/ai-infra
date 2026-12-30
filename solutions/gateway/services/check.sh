#!/bin/bash
# check.sh —— 部署后自检（容器/三门/证书/发现器名录——报告落 runtime/logs）
RUNTIME="${1:-$(dirname "$0")/../runtime}"
pass=0; fail=0
say() { echo "$1"; echo "$1" >> /dev/null; }
ok()  { echo "  ✓ $1"; pass=$((pass+1)); }
bad() { echo "  ✗ $1"; fail=$((fail+1)); }

echo "── gateway 自检报告（$(date '+%F %T')）──"
echo "[容器]"
for c in gateway-net gateway-app; do
  st=$(docker inspect -f '{{.State.Status}}' "$c" 2>/dev/null || echo "missing")
  [ "$st" = "running" ] && ok "$c running" || bad "$c=$st"
done
echo "[三门探针]"
r=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 8 https://127.0.0.1:443/ 2>/dev/null)
[ "$r" = "200" ] && ok "LAN/宿主 443=$r" || bad "宿主 443=$r"
r=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 8 https://10.126.126.10:443/ 2>/dev/null)
[ "$r" = "200" ] && ok "EasyTier 10.126.126.10:443=$r" || bad "EasyTier=$r"
dns=$(docker exec gateway-net sh -c 'cat /opt/ai-infra/reports/vpn/tailscale.json 2>/dev/null' | python3 -c 'import json,sys; print(json.load(sys.stdin).get("dns_name",""))' 2>/dev/null || true)
if [ -n "$dns" ]; then
  r=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 8 --resolve "$dns:443:127.0.0.1" "https://$dns/" 2>/dev/null)
  [ "$r" = "200" ] && ok "Tailscale $dns=$r" || bad "Tailscale $dns=$r"
else
  echo "  ⏭ Tailscale 门未就绪（凭据待补/State 未落）"
fi
echo "[证书有效期]"
for c in "$RUNTIME/certs/gateway.crt" "$RUNTIME/certs-ts/ts.crt"; do
  [ -f "$c" ] && { d=$(openssl x509 -in "$c" -noout -enddate 2>/dev/null | cut -d= -f2); echo "  $c → $d"; }
done
echo "[发现器名录]"
reg="$RUNTIME/shared-conf/registry.json"
[ -f "$reg" ] && python3 -c "
import json,sys
d=json.load(open('$reg'))
print('  containers:', [c['name'] for c in d.get('containers',[])])
" 2>/dev/null || echo "  registry.json 未落（发现器日志 runtime/logs/net-discover.log）"
echo "── 汇总: $pass PASS / $fail FAIL ──"
exit $fail
