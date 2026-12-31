#!/bin/bash
# gateway-serve.sh —— 第二阶段最小实现：空 homepage 三门可访问（网关本体=caddy 单进程）
# 形态选型（需求方拍板容器载体）：
#   net 容器（gateway-net，Stage1 常驻）持有 TS/ET 网络状态；
#   本体容器 --network container:gateway-net **共享网络栈**——TS tun/ET tun/端口
#   全在共享栈，caddy 443 三门流量直达（零状态文件接力）；state/certs 挂载同宿主目录。
# 三门：LAN=宿主 8000→443 多 SAN 自签；TS=MagicDNS 域名官方证书 SNI；ET=固定 IP 多 SAN。
# 用法: gateway-serve.sh <部署根> <CONFIG_YAML>
set -u
ROOT="${1:?用法: gateway-serve.sh <部署根> <CONFIG_YAML>}"
CFG="${2:?缺 CONFIG_YAML}"
Vpn="$ROOT/reports/vpn"
Net="gateway-net"

log() { echo "stage2: $*"; }

# -1) ET toml 经 shared-conf 目录中转（compose 目录挂载——file-bind mountpoint 不可预建）
ET_SRC=$(python3 -c "import yaml; print((yaml.safe_load(open('$CFG')).get('components',{}).get('easytier',{}).get('config_file')) or '')" 2>/dev/null)
if [ -n "$ET_SRC" ] && [ -f "$ET_SRC" ]; then
  mkdir -p "$ROOT/shared-conf/easytier"
  cp "$ET_SRC" "$ROOT/shared-conf/easytier/config.toml"
  log "ET toml 中转落位: $ET_SRC → runtime/shared-conf/easytier/config.toml"
fi

# 0) 前置：net 容器在位（Stage1 产物）
docker inspect "$Net" > /dev/null 2>&1 || { echo "❌ gateway-net 不在位——请先 make up（Stage1）"; exit 1; }
log "前置 ✓ $Net 常驻（Stage1 网络状态保持）"

# 1) 状态表 → 空 homepage index.html 渲染
python3 - "$Vpn/network-status.json" "$ROOT/homepage" << 'PYEOF'
import json, sys, os, time
status_path, out_dir = sys.argv[1], sys.argv[2]
os.makedirs(out_dir, exist_ok=True)
try:
    table = json.load(open(status_path, encoding="utf-8"))
except Exception:
    table = []
rows = []
ok_n = 0
for e in table:
    ok = e.get("status") == "成功"
    ok_n += 1 if ok else 0
    mark = "✓" if ok else "⏭"
    rows.append(f"<tr><td>{e.get('gate')}</td><td><a href='{e.get('url') or '#'}'>{e.get('url') or '—'}</a></td>"
                f"<td>{mark} {e.get('status')}</td><td>{e.get('artifact') or ''}</td></tr>")
summary = f"{ok_n}/{len(table)}"
now = time.strftime("%Y-%m-%d %H:%M:%S")
html = f"""<!doctype html><html lang=zh><head><meta charset=utf-8><title>gateway 网关</title>
<style>body{{font-family:system-ui;margin:40px;background:#f7f9fb}}h1{{color:#1a5fb4}}
table{{border-collapse:collapse;background:#fff}}td,th{{border:1px solid #ddd;padding:8px 14px}}
a{{color:#1a5fb4}}.meta{{color:#888;font-size:.9em}}</style></head><body>
<h1>gateway 网关 · Stage2</h1><p class=meta>生成时间 {now} · 网段就绪 {summary}</p>
<table><tr><th>门</th><th>地址</th><th>状态</th><th>产物</th></tr>{''.join(rows)}</table>
<p class=meta>Stage1 纯网络容器（gateway-net）常驻持有 TS/ET 网络状态；本容器=caddy 单进程静态首页。
Tailscale 门走官方证书（浏览器零警告）；LAN/ET 门=多 SAN 自签（首访手动信任）。</p></body></html>"""
open(os.path.join(out_dir, "index.html"), "w", encoding="utf-8").write(html)
print("stage2: homepage 渲染完成（%s）" % out_dir)
PYEOF

# 1.5) 发现器起始全量（discover.caddy 生成——Caddyfile import 前置产物）
mkdir -p "$ROOT"
docker run --rm --network host -v /home/jenkins/.zeek/infra/work-gateway/solutions/gateway/services:/opt/ai-infra/scripts:ro -v /home/jenkins/.zeek/infra/work-gateway/solutions/gateway/services:/opt/ai-infra/scripts:ro -v "$ROOT:/opt/ai-infra/shared-conf"   -v /var/run/docker.sock:/var/run/docker.sock:ro   --entrypoint python3 ghcr.io/zeek-zhao/ai-infra/gateway:stable   /opt/ai-infra/scripts/net-discover.py --once > /dev/null 2>&1 ||   echo "stage2: 发现器起始渲染失败（继续——caddy import 缺省空）"

# 2) 最小 Caddyfile（三门站点：多 SAN catch-all + TS 官方证书 SNI）
mkdir -p "$ROOT/caddy"
TS_CRT="$ROOT/certs-ts/ts.crt"
TS_KEY="$ROOT/certs-ts/ts.key"
# TS 域名探测：tailscale.json（join-only 持久化真值）优先——构造回退（Self.dnsName 未同步）
TS_DNS=$(cat "$ROOT/reports/vpn/tailscale.json" 2>/dev/null | python3 -c "
import json, sys
d = json.load(sys.stdin)
print(d.get('dns_name') or '')
" 2>/dev/null || true)
if [ -z "$TS_DNS" ]; then
  TS_DNS=$(docker exec "$Net" sh -c 'tailscale --socket=/var/run/tailscale/tailscaled.sock status --json 2>/dev/null' | python3 -c "
import json, sys
d = json.load(sys.stdin)
s = d.get('Self') or {}
suffix = (d.get('CurrentTailnet') or {}).get('MagicDNSSuffix') or ''
hn = s.get('HostName') or 'gateway'
dns = (s.get('dnsName') or '').rstrip('.')
print(dns if dns else ((hn + '.' + suffix) if suffix else ''))
" 2>/dev/null || true)
fi
# cert 缺失=拉取兜底（net 容器 tailscale cert 一次——ACME 慢/失败=回退多 SAN+make next 补）
if [ -n "$TS_DNS" ] && [ ! -f "/home/jenkins/.zeek/infra/work-gateway/solutions/gateway/runtime/certs-ts/ts.crt" ]; then
  log "TS 证书缺失——net 容器 tailscale cert 拉取（300s）: $TS_DNS"
  docker exec "$Net" tailscale --socket=/var/run/tailscale/tailscaled.sock \
    cert --cert-file /etc/caddy/certs-ts/ts.crt --key-file /etc/caddy/certs-ts/ts.key \
    "$TS_DNS" > /dev/null 2>&1 || log "cert 拉取失败——回退多 SAN 自签（make next 可补）"
fi
if [ -z "$TS_DNS" ] || [ ! -f "$TS_CRT" ]; then
  TS_DNS=""
fi
SAN_TS="DNS:gateway, DNS:gateway.lan, DNS:localhost, IP:127.0.0.1, IP:10.22.67.214, IP:10.126.126.10"
CERT_DIR="$ROOT/certs"
mkdir -p "$CERT_DIR"
if [ ! -s "$CERT_DIR/gateway.crt" ]; then
  docker run --rm -v "$CERT_DIR:/out" --entrypoint bash ghcr.io/zeek-zhao/ai-infra/gateway:stable -c \
    "openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 825 -keyout /out/gateway.key -out /out/gateway.crt -subj '/CN=gateway/O=ai-infra' -addext 'subjectAltName=$SAN_TS' && chmod 0600 /out/gateway.key"
fi
{
  echo "{
	admin localhost:2019
}"
  echo "https://:443 {"
  echo "	tls /certs/gateway.crt /certs/gateway.key"
  echo "	root * /srv/homepage"
  echo "	file_server"
  echo "	import /etc/caddy/discover.caddy"
  echo "}"
  echo "http://:8000 {"
  echo "	root * /srv/homepage"
  echo "	file_server"
  echo "}"
  if [ -f "/home/jenkins/.zeek/infra/work-gateway/solutions/gateway/runtime/certs-ts/ts.crt" ]; then
    if [ -f "$ROOT/certs-ts/ts.crt" ]; then
      echo "https://$TS_DNS {"
      echo "	tls /certs-ts/ts.crt /certs-ts/ts.key"
      echo "	root * /srv/homepage"
      echo "	file_server"
      echo "}"
    fi
  fi
} > "$ROOT/shared-conf/caddy/Caddyfile"
# 发现器反代段拷入 caddy 配置目录（caddyfile import 路径=同目录）
cp "$ROOT/discover.caddy" "$ROOT/shared-conf/caddy/discover.caddy" 2>/dev/null || true
log "Caddyfile 渲染完成（TS 站点: ${TS_DNS:-无——官方证书未就绪，回退多 SAN}）"

# 3) 本体容器（v4.3 host 栈形态）：caddy 单进程+发现器（docker events 只读）
#    caddy 绑宿主 443（三门多 SAN/TS SNI）+8000（LAN 便捷口）；发现器监听
#    ai-infra-net 容器启停→名录渲染→caddy admin API 热加载（事件触发非轮询）
docker rm -f gateway-app 2>/dev/null || true
docker run -d --name gateway-app \
  --network host \
  -v "$ROOT/shared-conf/caddy:/etc/caddy" \
  -v "$ROOT/homepage:/srv/homepage:ro" \
  -v "$CERT_DIR:/certs:ro" \
  -v "$ROOT/certs-ts:/certs-ts:ro" \
  -v "$ROOT:/opt/ai-infra/shared-conf" \
  -v /var/run/docker.sock:/var/run/docker.sock:ro \
  --entrypoint sh \
  ghcr.io/zeek-zhao/ai-infra/gateway:stable -c '
    python3 /opt/ai-infra/scripts/net-discover.py >> /var/log/net-discover.log 2>&1 &
    caddy run --config /etc/caddy/Caddyfile --adapter caddyfile' || {
  echo "❌ 本体容器拉起失败"; exit 1; }
sleep 3
log "本体容器 gateway-app 已起（host 栈：caddy 443/8000 三门+发现器常驻）"
