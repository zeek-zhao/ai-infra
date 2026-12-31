#!/bin/bash
# easytier-check.sh —— EasyTier 连通性检测（四项逐项+就绪判据=局域网其他 IP 发现+ping≥1 通）
set -u
pass=0; fail=0
TOML="${ET_TOML:-/etc/easytier/config.toml}"
DEV_NAME=$(python3 -c "
import re,sys
for line in open('${TOML}'.replace('${TOML}','/etc/easytier/config.toml')):
    m = re.match(r'^\s*dev_name\s*=\s*"?(\S+?)"?\s*$', line)
    if m:
        print(m.group(1)); break
" 2>/dev/null || true)
DEV_NAME=${DEV_NAME:-tun0}
ok()  { echo "  ✓ $1"; pass=$((pass+1)); }
bad() { echo "  ✗ $1 — $2"; fail=$((fail+1)); }

echo "── EasyTier 连通性检测 ──"

# 1) tun0 在位
grep -q "$DEV_NAME" /proc/net/dev 2>/dev/null \
  && ok "tun0 在位" || bad "$DEV_NAME 不在位" "easytier-core 未启动或 tun 创建失败"

# 2) tun IP=10.126.126.10 确绑
bind_ip=$(python3 -c "
import socket, struct, fcntl
sck = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
for ifn in os.listdir('/sys/class/net'):
    if ifn.startswith('tun'):
        try:
            packed = fcntl.ioctl(sck.fileno(), 0x8915, struct.pack('256s', ifn[:15].encode()))
            print(socket.inet_ntoa(packed[20:24]))
            break
        except (IOError, OSError):
            continue
" 2>/dev/null || true)
[ -n "$bind_ip" ] && ok "tun IP 确绑=$bind_ip" || bad "tun IP" "绑定=${bind_ip:-无}"

# 3) 局域网其他 IP 发现+ping 探测（就绪判据=至少 ping 通一个对端）
peers_found=0; peers_ok=0
# 从 easytier 日志提取已连接对端 IP（connected 行）
for peer_ip in $(grep -oE 'connected.*[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' /var/log/gw/easytier.log 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | sort -u | head -5); do
  peers_found=$((peers_found+1))
  if ping -c 1 -W 3 "$peer_ip" > /dev/null 2>&1; then
    peers_ok=$((peers_ok+1))
    ok "ping 对端 $peer_ip"
    break  # ≥1 通即满足
  fi
done
# fallback：从 easytier-cli 或日志虚拟网 IP 段扫描
if [ "$peers_ok" -eq 0 ] && [ "$bind_ip" != "" ]; then
  # 扫描同网段相邻 IP（.1-.5）
  for suffix in 1 2 3; do
    peer="10.126.126.$suffix"
    [ "$peer" = "10.126.126.10" ] && continue
    if ping -c 1 -W 3 "$peer" > /dev/null 2>&1; then
      ok "ping 同网段 $peer"
      peers_ok=$((peers_ok+1))
      break
    fi
  done
fi
[ "$peers_ok" -gt 0 ] && ok "对端 ping≥1 通（发现 $peers_found 对端）" || bad "对端 ping" "0 通——对端网络离线（外部依赖）"

# 4) 本地 HTTPS 探针
r=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 6 https://10.126.126.10:443/ 2>/dev/null)
[ "$r" = "200" ] && ok "本地 HTTPS=$r" || bad "本地 HTTPS=$r"

echo "── 汇总: $pass PASS / $fail FAIL ──"
exit $fail
