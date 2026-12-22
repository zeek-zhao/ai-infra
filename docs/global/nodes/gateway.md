# Dockerfile.gateway ★唯一宿主出口

| 项 | 值 |
|---|---|
| FROM | base（ai-infra 现役方案） |
| 全名 | ghcr.io/zeek-zhao/ai-infra/gateway:<tag> |
| 状态 | 现役；本次按需求方批注增补组件与端口口径 |

## 装什么（构建期预下载，运行期零联网）
- Caddy（官方 GitHub release，探测最新）、tailscale（探测最新）、**xray（默认启用，需求方 2026-12-23 拍板）**、sing-box（可选切换组件，同双装）、cloudflared（探测最新）
- **EasyTier（新增，需求方 2026-12-23）**
- **homepage（移入网关，默认启用：进网关即 homepage；原独立 mirror/homepage 撤销）**
- **homepage（移入网关，需求方 2026-12-23；原独立 mirror/homepage 撤销）**
- bats、python3-yaml（自检/渲染）
- 组件默认全关，**homepage 除外（默认启用）**，按配置启停

## 端口策略【可配置】
| 模式 | HTTPS | VPN | 宿主映射 |
|---|---|---|---|
| 局域网直连（默认，防火墙受限） | **8000**（默认，可配） | **9999**（默认，可配） | 仅这两个 ✅ |
| 隧道模式（CF/TS/EasyTier 直连容器） | 标准端口（443 等） | 标准端口 | 0 映射，流量走隧道 |

## 职责
- 反代转发所有服务容器端口（devbox-ssh:7681/8081/8082、devbox-dsh:8080、mcp-gw:8888、magpie:3425/3430）
- SSH 说明：HTTP 反代不能代理 SSH（协议限制），SSH 走 Tailscale SSH/EasyTier 网内直达；兜底宿主 8888→容器 22 直映射（devbox-ssh 层承载）
