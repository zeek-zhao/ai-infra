#!/bin/bash
# ts-check —— TS 门连通探针（状态在位/IPv4/MagicDNS/官方证书——四项逐项）
# 容器内执行（per 服务 Makefile / 总检经 docker exec）；报告/证书子路径经 env 可覆写（测试下沉）。
set -u
REPORT_DIR="${NET_REPORT_DIR:-/data/reports}"
CERT_DIR="${TS_CERT_DIR:-/data/certs-ts}"
SOCK=/var/run/tailscale/tailscaled.sock
pass=0; fail=0
ok(){ echo "  ✓ $1"; pass=$((pass+1)); }
bad(){ echo "  ✗ $1 — $2"; fail=$((fail+1)); }
echo "── TS 门连通探针 ──"
st=$(tailscale --socket=$SOCK status --json 2>/dev/null | python3 -c 'import json,sys
try:
    d=json.load(sys.stdin); s=d.get("Self") or {}
    print("online" if s.get("Online") else ("in-network" if s else "not-in-network"))
except Exception: print("status parse failed")')
[ "$st" = "online" ] && ok "tailscale 状态在位（online）" || bad "tailscale 状态" "$st"
ip4=$(tailscale --socket=$SOCK ip -4 2>/dev/null | head -1)
[ -n "$ip4" ] && ok "TS IPv4=$ip4" || bad "TS IPv4" "未获"
J="$REPORT_DIR/tailscale.json"
dns=$(python3 - "$J" <<'PY'
import json,sys
try: print(json.load(open(sys.argv[1])).get("dns_name",""))
except Exception: print("")
PY
)
short="${TS_NAME:-gateway}"
base=${dns%%.*}
if [ -n "$dns" ] && [ "$base" = "$short" ]; then
  ok "MagicDNS 域名=$dns（精确匹配）"
elif [ -n "$dns" ]; then
  bad "MagicDNS 域名" "=$dns 变体（期望 $short.<tailnet> 精确——变体即撞名）"
else
  bad "MagicDNS 域名" "未获（MagicDNS/HTTPS 管理面开关核对——ts-magicdns-guide.md）"
fi
crt="$CERT_DIR/ts.crt"
if [ -f "$crt" ]; then
  d=$(openssl x509 -in "$crt" -noout -enddate 2>/dev/null | cut -d= -f2)
  ok "官方证书在位（$d）"
else
  bad "官方证书" "$crt 不在位（setup 拉取待 tailnet HTTPS 就绪）"
fi
echo "── 汇总: $pass PASS / $fail FAIL ──"
exit $fail
