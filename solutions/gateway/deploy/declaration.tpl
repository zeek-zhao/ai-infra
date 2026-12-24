# solutions/gateway/deploy/declaration.tpl —— gateway 部署声明模板（阶段 G 补建；B5-3）
# 真源：config/ports.yaml（gateway https 8000 / vpn 9999 宿主映射可配；homepage 3000 host null 经网关）
# 组件开关渲染位：GATEWAY_* 启用集经 gw_render_entries 拼装 Caddy 入口（全关默认=纯局域网基线）
# 对齐 nodes/gateway.md：唯一宿主出口；隧道模式 0 映射（host null 语义）
name=gateway
image={{IMAGE_REF}}
port={{PORT}}
host_port_https={{HOST_PORT_HTTPS}}
host_port_vpn={{HOST_PORT_VPN}}
published={{PUBLISHED}}
probe=for i in 1 2 3 4 5 6; do curl -sk https://127.0.0.1:8000/ 2>/dev/null | grep -q gateway && exit 0; sleep 1; done; exit 1
# 组件开关（渲染位——gw_render_entries 启用集输出 Caddy 片段；homepage 默认启用 D20）
gateway_homepage={{GATEWAY_HOMEPAGE}}
gateway_tailscale={{GATEWAY_TAILSCALE}}
gateway_easytier={{GATEWAY_EASYTIER}}
gateway_cloudflared={{GATEWAY_CLOUDFLARED}}
gateway_vpn={{GATEWAY_VPN}}
# Caddy 入口配置产物（gw_render_entries 输出，挂载 /etc/caddy/Caddyfile）
caddyfile={{CADDYFILE}}

# 统一质检中心（R-A）：docker.sock 只读挂载（homepage.* 标签动态发现+容器纳管检测）
# sock_ro=true → 部署编排 -v /var/run/docker.sock:/var/run/docker.sock:ro
sock_ro={{SOCK_RO}}
# 自检守护进程（容器内 127.0.0.1:9998 → Caddy /selfcheck/* 反代）
selfcheck_port={{SELFCHECK_PORT}}
# G+D 同网互通（容器名解析——bridge 默认不支持名解析；部署编排前置 docker network create）
network={{NETWORK}}
# 批 2 收敛：HTTPS 端口参数化（entrypoint/caddy 传导）与 dev 归一参数直达
gw_https_port={{GW_HTTPS_PORT}}
puid={{PUID}}
pgid={{PGID}}
