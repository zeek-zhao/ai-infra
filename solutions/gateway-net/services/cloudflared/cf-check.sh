#!/bin/bash
# cf-check —— CF 门探针（run token 在位/run 进程/状态表/公网域名 DNS——网络层；
# 公网 200 端到端=经 caddy 的 app 域联调项，本探针止于网络层）。
set -u
CREDS_DIR="${CF_CREDS_DIR:-/data/cloudflared}"
REPORT_DIR="${NET_REPORT_DIR:-/data/reports}"
pass=0; fail=0
ok(){ echo "  ✓ $1"; pass=$((pass+1)); }
bad(){ echo "  ✗ $1 — $2"; fail=$((fail+1)); }
echo "── cloudflared 门连通探针 ──"
T="$CREDS_DIR/tunnel-token"
[ -s "$T" ] && ok "run token 在位（权限 $(stat -c %a "$T" 2>/dev/null)）" || bad "run token" "$T 不在位（setup 未跑或凭据待补）"
if pgrep -x cloudflared >/dev/null 2>&1; then
  ok "cloudflared run 进程在位"
else
  bad "run 进程" "cloudflared 不在跑（supervisord cloudflared-run 核对）"
fi
J="$REPORT_DIR/cloudflared.json"
pub=$(python3 - "$J" <<'PY'
import json,sys
try: print(json.load(open(sys.argv[1])).get("public",""))
except Exception: print("")
PY
)
if [ -n "$pub" ]; then
  host=${pub#https://}
  if getent hosts "$host" >/dev/null 2>&1; then
    ok "公网域名 DNS 在位=$host"
  else
    bad "公网域名 DNS" "$host 未解析（CNAME 传播/zone 核对）"
  fi
else
  bad "状态表" "cloudflared.json 未落或 public 未获（setup 未跑或凭据待补）"
fi
echo "── 汇总: $pass PASS / $fail FAIL ──"
exit $fail
