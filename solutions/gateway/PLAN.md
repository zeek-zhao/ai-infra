# gateway 网络架构优化方案（PLAN v4——零代码改动方案轮；需求方确认后实施）

> v4 追加三项：①检测按服务拆分 ②Makefile 零逻辑强化 ③每网络服务独立 supervisord。
> 既有维持：TS 手动指引/单挂载禁双/删除清单/TS 状态持久化/ET toml 单源。

## 1) 检测按服务拆分

### 新增 make 目标（每门一独立 make 目标+独立检测脚本）
| make 目标 | 检测脚本 | 检测项 |
|---|---|---|
| make et-check | services/easytier-check.sh | tun 在位/IP 确绑/局域网发现+ping≥1/本地 HTTPS |
| make ts-check | services/ts-check.sh | tailscaled 进程/join 态/MagicDNS 域名/官方证书/HTTPS |
| make cf-check | services/cf-check.sh | tunnel 创建态/域名解析/ingress/HTTPS |
| make check | 调用以上三个 + 容器状态 | 全绿汇总（PASS/FAIL 计数） |

### 检测脚本形态
每脚本独立 bash 文件（services/ 目录）——`bash services/xxx-check.sh` 直接调用；
make 目标仅 shell 一行调用（零内联逻辑 ✓ 语言卫生规范持续）。

## 2) Makefile 零逻辑强化

### 原则
全部 make 目标=仅调现成脚本（shell 一行）——零内联函数/逻辑/多行 python/awk——
语言卫生规范强化持续实施。

### 改造清单
- Makefile 当前 up/check/et-check 内联逻辑 → 独立脚本（Makefile 仅调）
- compose/.env 渲染 = env-render.py（既有独立脚本 ✓）
- certgen SAN = easytier-ip.py + certgen.sh（既有独立脚本 ✓）
- 状态表渲染 = stage1-report.py（既有独立脚本 ✓）
- 连通探针 = easytier-check.sh/ts-check.sh/cf-check.sh（新增独立脚本）

## 3) 每网络服务独立 supervisord

### 原则
tailscale/easytier/cloudflared 各一 mini supervisord conf（每服务一实例）——
重启/调试一个网络服务不影响其他（进程隔离保证）。

### conf 清单（services/ 目录——compose volumes 挂载）
| conf | program | 端口 | 日志 |
|---|---|---|---|
| supervisord-tailscale.conf | tailscaled | --state=/var/lib/tailscale --socket | runtime/logs/gw/tailscaled.log/.err |
| supervisord-easytier.conf | easytier-core -c /etc/easytier/config.toml | — | runtime/logs/gw/easytier.log/.err |
| supervisord-cloudflared.conf | cloudflared tunnel --no-autoupdate run | --token via env | runtime/logs/gw/cloudflared.log/.err |

### 套接字/日志/状态 per 服务独立路径
| 服务 | supervisor.sock | 日志 | 状态 |
|---|---|---|---|
| tailscale | /var/log/gw/ts-super.sock | runtime/logs/gw/tailscaled.* | runtime/reports/vpn/tailscale.json |
| easytier | /var/log/gw/et-super.sock | runtime/logs/gw/easytier.* | runtime/reports/vpn/easytier.json |
| cloudflared | /var/log/gw/cf-super.sock | runtime/logs/gw/cloudflared.* | runtime/reports/vpn/cloudflared.json |

### compose command 改造
```yaml
gateway-net:
  entrypoint: ["sh", "-c"]
  command: |
    mkdir -p /etc/easytier /var/log/gw/ts /var/log/gw/et /var/log/gw/cf
    supervisord -c /opt/ai-infra/scripts/supervisord-tailscale.conf &
    supervisord -c /opt/ai-infra/scripts/supervisord-easytier.conf &
    supervisord -c /opt/ai-infra/scripts/supervisord-cloudflared.conf &
    wait
```
- 每服务独立 supervisord 进程——`docker exec gateway-net supervisorctl -c <conf> restart easytier`
  仅重启 easytier（tailscale/cloudflared 不受影响 ✓ 进程隔离保证）

## 4) 验证矩阵

| 验证项 | 形态 |
|---|---|
| 单服务重启隔离 | restart easytier → tailscale/cloudflared 不受影响（RUNNING 保持） |
| et-check 逐项绿 | tun0/tun IP/局域网发现/ping/本地 HTTPS |
| ts-check 逐项绿 | tailscaled/join/MagicDNS/证书/HTTPS |
| cf-check 逐项绿 | tunnel/域名/ingress |
| 总 check 汇总 | 三脚本 PASS/FAIL 计数 |
| bats 回归 | 全量 |
| 三门 curl | LAN/TS/ET 逐门 200 |

## 5) 已知限制
- supervisord 多实例=每服务独立 PID/sock/log——进程隔离保证但资源开销略增
- cloudflared token 依赖凭据传导链（impl-19 既有——凭据在位才 autostart）
