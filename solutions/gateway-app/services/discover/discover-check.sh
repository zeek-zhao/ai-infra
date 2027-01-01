#!/bin/bash
# discover-check —— 名录/页面新鲜度+docker.sock 可达+网络可见探针（容器内执行）
# 新鲜度阈值=max(3×兜底周期,180s)；exit rc=FAIL 数。
set -u
APP_DATA="${APP_DATA_DIR:-/mnt/app-data}"
pass=0; fail=0
ok(){ echo "  ✓ $1"; pass=$((pass+1)); }
bad(){ echo "  ✗ $1 — $2"; fail=$((fail+1)); }

echo "── discover-check ──"

REG="$APP_DATA/discover/registry.json"
PAGE="$APP_DATA/net-page/index.html"
REFRESH="${NET_PAGE_REFRESH:-60}"
THRESHOLD=$((REFRESH * 3)); [ "$THRESHOLD" -lt 180 ] && THRESHOLD=180
now=$(date +%s)

if [ -s "$REG" ]; then
  mt=$(stat -c %Y "$REG" 2>/dev/null || echo 0)
  age=$((now - mt))
  [ "$age" -le "$THRESHOLD" ] && ok "名录新鲜（registry.json age=${age}s≤${THRESHOLD}s）" || bad "名录新鲜度" "age=${age}s>${THRESHOLD}s"
else
  bad "名录文件" "registry.json 未在位"
fi

if [ -s "$PAGE" ]; then
  mt=$(stat -c %Y "$PAGE" 2>/dev/null || echo 0)
  age=$((now - mt))
  [ "$age" -le "$THRESHOLD" ] && ok "NET 页面新鲜（index.html age=${age}s≤${THRESHOLD}s）" || bad "NET 页面新鲜度" "age=${age}s>${THRESHOLD}s"
else
  bad "NET 页面文件" "index.html 未在位"
fi

sock_rc=$(python3 - <<'PYEOF'
import os, socket
try:
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(8)
    s.connect(os.environ.get("DOCKER_SOCKET", "/var/run/docker.sock"))
    s.sendall(b"GET /containers/json HTTP/1.0\r\nHost: docker\r\n\r\n")
    buf = s.recv(65536)
    s.close()
    print(0 if buf else 1)
except Exception:
    print(1)
PYEOF
)
[ "$sock_rc" = "0" ] && ok "docker.sock 只读可达（/containers/json）" || bad "docker.sock" "不可达 rc=$sock_rc"

net_rc=$(python3 - <<'PYEOF'
import os, socket, json
nets = [n for n in os.environ.get("DISCOVER_NETWORKS", "").split() if n]
try:
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(8)
    s.connect(os.environ.get("DOCKER_SOCKET", "/var/run/docker.sock"))
    s.sendall(b"GET /networks HTTP/1.0\r\nHost: docker\r\n\r\n")
    buf = b""
    while True:
        c = s.recv(65536)
        if not c: break
        buf += c
    s.close()
    body = json.loads(buf.split(b"\r\n\r\n", 1)[-1].decode(errors="replace"))
    names = {n.get("Name") for n in body}
    hit = [n for n in nets if n in names]
    print(0 if hit else 1)
except Exception:
    print(1)
PYEOF
)
[ "$net_rc" = "0" ] && ok "配置网络列表可见（DISCOVER_NETWORKS）" || bad "配置网络可见性" "零命中 rc=$net_rc"

echo "── discover-check 汇总: $pass PASS / $fail FAIL ──"
exit "$fail"
