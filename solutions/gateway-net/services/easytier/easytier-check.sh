#!/bin/bash
# easytier-check —— ET 门探针+就绪判据（toml 驱动：dev_name/ipv4 按配置匹配——零写死）
# 就绪判据（plan.md §3，多条件齐=就绪缺一即不就绪）：
#   tun 设备在位 + tun IP 确绑（按 toml 匹配）+ 局域网发现>0 + ping ≥1 通。
set -u
TOML="${EASYTIER_TOML:-/etc/easytier/config.toml}"
pass=0; fail=0
ok(){ echo "  ✓ $1"; pass=$((pass+1)); }
bad(){ echo "  ✗ $1 — $2"; fail=$((fail+1)); }
DEV_NAME=$(python3 - "$TOML" <<'PY' 2>/dev/null || true
import re,sys
try:
    for line in open(sys.argv[1],encoding="utf-8"):
        m=re.match(r'^\s*dev_name\s*=\s*"?([A-Za-z0-9_-]+)"?\s*$',line)
        if m: print(m.group(1)); break
except Exception: pass
PY
)
DEV_NAME=${DEV_NAME:-tun0}
STATIC_IP=$(python3 - "$TOML" <<'PY' 2>/dev/null || true
import re,sys
try:
    for line in open(sys.argv[1],encoding="utf-8"):
        m=re.match(r'^\s*ipv4\s*=\s*"(\d{1,3}(?:\.\d{1,3}){3})(?:/\d{1,2})?"',line)
        if m: print(m.group(1)); break
except Exception: pass
PY
)
echo "── EasyTier 门连通探针（toml: dev_name=$DEV_NAME ipv4=${STATIC_IP:-自动}）──"
# 1) tun 设备在位（按 toml dev_name 匹配优先；缺失回落首个 tun*——如实标注）
IFACE=""
for i in $(ls /sys/class/net 2>/dev/null); do
  case "$i" in "$DEV_NAME") IFACE="$i"; break;; esac
done
if [ -z "$IFACE" ]; then
  for i in $(ls /sys/class/net 2>/dev/null); do case "$i" in tun*) IFACE="$i"; break;; esac; done
fi
[ -n "$IFACE" ] && ok "tun 设备在位（$IFACE）" || bad "tun 设备" "easytier-core 未启动或 tun 创建失败"
# 2) tun IP 确绑（按 toml ipv4 匹配——SIOCGIFADDR ioctl）
BIND_IP=""
if [ -n "$IFACE" ]; then
  BIND_IP=$(python3 - "$IFACE" <<'PY'
import socket,struct,fcntl,sys
s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM)
try:
    p=fcntl.ioctl(s.fileno(),0x8915,struct.pack("256s",sys.argv[1][:15].encode()))
    print(socket.inet_ntoa(p[20:24]))
except Exception: print("")
PY
)
fi
if [ -n "$BIND_IP" ]; then
  if [ -z "$STATIC_IP" ] || [ "$BIND_IP" = "$STATIC_IP" ]; then
    ok "tun IP 确绑=$BIND_IP"
  else
    bad "tun IP 确绑" "绑定=$BIND_IP 静态=$STATIC_IP 疑冲突（改 toml ipv4 或确认网内独占）"
  fi
else
  bad "tun IP 确绑" "绑定=无"
fi
# 3) 局域网发现+ping≥1 通（子网前缀按 toml ipv4 推导——零硬编码；/24 全段并行探测秒级完成）
peers_found=0
peer_list=""
if [ -n "$STATIC_IP" ]; then
  prefix=$(echo "$STATIC_IP" | cut -d. -f1-3)
  tmpd=$(mktemp -d)
  for n in $(seq 1 254); do
    peer="$prefix.$n"
    [ "$peer" = "$STATIC_IP" ] && continue
    ( ping -c1 -W1 "$peer" >/dev/null 2>&1 && echo "$peer" >> "$tmpd/hits" ) &
  done
  wait
  if [ -f "$tmpd/hits" ]; then
    peers_found=$(wc -l < "$tmpd/hits")
    peer_list=$(sort -t. -k4 -n "$tmpd/hits" | tr '\n' ' ')
  fi
  rm -rf "$tmpd"
fi
[ "$peers_found" -gt 0 ] && ok "局域网发现+ping≥1 通（发现 $peers_found: ${peer_list}）" || bad "局域网发现/ping" "0 通——对端离线或虚拟网未互联（外部依赖，如实判不就绪）"
# 4) setup 核验在位（easytier.json）
J="${NET_REPORT_DIR:-/data/reports}/easytier.json"
[ -f "$J" ] && ok "setup 核验在位（easytier.json）" || bad "setup 核验" "easytier.json 未落（toml 未挂载或 setup 未跑）"
echo "── 汇总: $pass PASS / $fail FAIL ──"
exit $fail
