# gateway-net 迁移指南（migration.md——从 gateway 拆出步骤/路径映射/验收）

## 从 gateway 拆出步骤
1. mkdir solutions/gateway-net + git 初始化
2. cp services/{tailscale,easytier,cloudflared,discover} 相关脚本 → gateway-net/services/<服务>/
3. cp compose/docker-compose.yml → gateway-net/compose/（gateway 特化改写）
4. Makefile 重写（compose 薄层+per 服务目标）
5. gateway.yaml → gateway-net.yaml（凭据/gitignore 同纪律）
6. 删除 gateway 侧相关文件（退役确认——compose 形态零消费实证）

## 路径映射
| 原（gateway） | 新（gateway-net） | 说明 |
|---|---|---|
| services/tailscale-setup.py | services/tailscale/tailscale-setup.py | 目录拆分 |
| services/easytier-setup.py | services/easytier/easytier-setup.py | 同上 |
| services/cloudflared-setup.py | services/cloudflared/cloudflared-setup.py | 同上 |
| services/net-discover.py | services/discover/net-discover.py | 同上 |
| runtime/certs-ts | runtime/certs-ts（同结构） | 无变化 |
| output/reports/vpn | runtime/reports/vpn | output→runtime |

## 验收
- make config/env/up/check 全链绿
- 三门 200 实测
- gateway 零消费引用残留（grep=0）
