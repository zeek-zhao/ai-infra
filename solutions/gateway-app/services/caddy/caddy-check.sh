#!/bin/bash
# caddy-check —— 三门 serving+/net 页面探针（容器内执行；python3 内置栈零 curl 依赖）
# 门地址源=消费卷状态表（零 toml 解析）；certs-ts 条件产物缺失=WARN 不计 FAIL（如实报口径）；
# exit rc=FAIL 数。消费卷：NET_DATA_DIR；LAN_PORT 供第二入口探针。
set -u
NET_DATA="${NET_DATA_DIR:-/mnt/net-data}"
LAN_PORT="${LAN_PORT:-8000}"
pass=0; fail=0; warn=0
ok(){ echo "  ✓ $1"; pass=$((pass+1)); }
bad(){ echo "  ✗ $1 — $2"; fail=$((fail+1)); }
warn(){ echo "  ⚠ $1 — $2"; warn=$((warn+1)); }

# probe <host> <ip> <port> <path> —— SNI=host 连 ip（零 DNS 依赖；Host 头=host）
probe(){ python3 - "$1" "$2" "$3" "$4" <<'PYEOF'
import socket, ssl, sys
host, ip, port, path = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
ctx = ssl.create_default_context(); ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE
s = socket.create_connection((ip, int(port)), timeout=8)
ss = ctx.wrap_socket(s, server_hostname=host)
ss.sendall(f"GET {path} HTTP/1.0\r\nHost: {host}\r\n\r\n".encode())
buf = ss.recv(4096).decode(errors="replace").splitlines()
ss.close()
print(buf[0].split()[1] if buf else "0")
PYEOF
}

echo "── caddy-check（实例 NET_MODE=$NET_MODE）──"

# 证书在位（门证书必须；certs-ts 条件产物 WARN）
if [ -s "$NET_DATA/certs/gateway-net.crt" ]; then ok "门证书在位（certs/gateway-net.crt）"; else bad "门证书" "未在位（net 侧 cert-gen 产出缺失）"; fi
if [ -s "$NET_DATA/certs-ts/ts.crt" ]; then ok "TS 官方证书在位（certs-ts/ts.crt）"; else warn "TS 官方证书" "certs-ts 未在位（条件产物——TS 门降级门证书口径，如实报）"; fi

# LAN 门（兜底站点 healthz）
rc=$(probe localhost 127.0.0.1 443 /healthz 2>/dev/null) && [ "$rc" = "200" ] && ok "LAN 门 443 healthz=200" || bad "LAN 门 443" "rc=$rc"
rc=$(probe localhost 127.0.0.1 "$LAN_PORT" /healthz 2>/dev/null) && [ "$rc" = "200" ] && ok "LAN 入口 $LAN_PORT healthz=200" || bad "LAN 入口 $LAN_PORT" "rc=$rc"

# TS/ET 门地址（消费卷状态表 url 键）
TS_INFO=$(python3 - "$NET_DATA" <<'PYEOF'
import json, sys
try:
    rows = json.load(open(sys.argv[1] + "/reports/network-status.json"))
except Exception:
    rows = []
ts = next((r for r in rows if r.get("gate") == "Tailscale"), {})
ts_host = str(ts.get("url", "") or "") if ts.get("status") == "成功" else ""
ts_ip = ""
try:
    tj = json.load(open(sys.argv[1] + "/reports/tailscale.json"))
    ts_ip = str(tj.get("ip4", "") or "").split("/")[0]
except Exception:
    pass
print(ts_host, ts_ip)
PYEOF
)
TS_HOST=$(printf %s "$TS_INFO" | cut -d' ' -f1)
TS_IP=$(printf %s "$TS_INFO" | cut -d' ' -f2)
ET_IP=$(python3 - "$NET_DATA" <<'PYEOF'
import json, sys
try:
    rows = json.load(open(sys.argv[1] + "/reports/network-status.json"))
    et = next((r for r in rows if r.get("gate") == "EasyTier"), {})
    print(str(et.get("url", "") or "") if et.get("status") == "成功" else "")
except Exception:
    print("")
PYEOF
)

if [ -n "$TS_HOST" ]; then
  ts_probe_ip="${TS_IP:-127.0.0.1}"
  rc=$(probe "$TS_HOST" "$ts_probe_ip" 443 /healthz 2>/dev/null) && [ "$rc" = "200" ] && ok "TS 门（$TS_HOST@$ts_probe_ip）healthz=200" || bad "TS 门（$TS_HOST）" "rc=$rc"
else
  warn "TS 门站点" "状态表 TS 行未就绪（条件产物口径——未渲染域名站点）"
fi
if [ -n "$ET_IP" ]; then
  rc=$(probe "$ET_IP" "$ET_IP" 443 /healthz 2>/dev/null) && [ "$rc" = "200" ] && ok "ET 门（$ET_IP）healthz=200" || bad "ET 门（$ET_IP）" "rc=$rc"
else
  warn "ET 门站点" "状态表 EasyTier 行未就绪（tun 绑定后 reload 刷新）"
fi

# NET 页面（/net/* 静态直出——net_page=true 时）
if [ "${NET_PAGE:-true}" = "true" ]; then
  rc=$(probe localhost 127.0.0.1 443 /net/ 2>/dev/null) && [ "$rc" = "200" ] && ok "NET 页面 /net/ 200" || bad "NET 页面 /net/" "rc=$rc"
fi

echo "── caddy-check 汇总: $pass PASS / $fail FAIL / $warn WARN ──"
exit "$fail"
