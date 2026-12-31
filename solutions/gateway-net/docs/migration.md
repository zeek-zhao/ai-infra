# gateway-net 迁移指南（migration.md——从 gateway 拆出/路径映射/验收清单）

> v6（2026-12-31，5372e89 回退后基线）：范围收敛后重写。验收三域=8 脚本迁移、引用链、回滚。

## 1 从 gateway 拆出步骤
1. 建骨架：mkdir solutions/gateway-net（树形=design.md §3）。
2. 8 脚本迁移：按 §2 映射表逐个迁移+落位改造（脚本内引用同步改）。
3. 检测拆分：gateway services/check.sh 的 TS/CF 段下沉派生 ts-check.sh / cf-check.sh（新文件）；ET 段=easytier-check.sh 平移+就绪判据三条件固化。
4. compose 重写：三网络服务形态（shared 默认+host override 叠加）；卷纪律=仅 toml bind ro。
5. Makefile 重写：顶层八目标薄层+per 服务 Makefile（零逻辑）。
6. 配置改版：gateway.yaml → gateway-net.yaml（凭据直接值/gitignore 同纪律；sample 键收敛 components.{tailscale,easytier,cloudflared}）。
7. 引用链同步：compose / Makefile / supervisord conf / docs 内 gateway→gateway-net 全量改指（§3.2）。
8. gateway 侧退役：删除清单（§3.3）执行前先零消费实证。

## 2 路径映射表

### 2.1 8 脚本迁移
| # | 原（solutions/gateway/） | 新（solutions/gateway-net/） | 落位改造 |
|---|---|---|---|
| 1 | services/tailscale-setup.py | services/tailscale/tailscale-setup.py | 随服务下沉；引用改同目录 |
| 2 | services/easytier-setup.py | services/easytier/easytier-setup.py | 同上 |
| 3 | services/cloudflared-setup.py | services/cloudflared/cloudflared-setup.py | 同上 |
| 4 | services/easytier-check.sh | services/easytier/easytier-check.sh | 就绪判据三条件固化 |
| 5 | services/env-render.py | env-render.py | 顶层（凭据渲染唯一入口） |
| 6 | services/network-prep.py | network-prep.py | 顶层（三门准备编排） |
| 7 | services/network-report.py | network-report.py | 顶层 |
| 8 | services/check.sh | check.sh | 顶层总检；TS/CF 段下沉派生新文件（ts-check.sh / cf-check.sh） |

### 2.2 产物与配置映射
| 原 | 新 | 说明 |
|---|---|---|
| gateway.sample.yaml / gateway.yaml | gateway-net.sample.yaml / gateway-net.yaml | 键收敛三组件；零 caddy/discover 键 |
| compose/docker-compose.yml | compose/docker-compose.yml + compose.host.yml | 双形态；shared 默认 |
| runtime/certs-ts | runtime/certs-ts | 同结构；挂载改卷 |
| runtime/shared-conf/easytier/config.toml 中转拷贝 | ${EASYTIER_CONFIG_FILE} 直挂 | 零中转拷贝（挂载跟随变量） |
| output/reports/vpn | runtime/reports | output→runtime |

### 2.3 不迁移清单（归 gateway-app 域，本方案零涉及）
services/net-discover.py、services/caddy/*.tpl、services/gateway-serve.sh、services/supervisord-app.conf、services/mdns-announce.py、services/route-sync.py、services/selfcheck-reporter.py、services/vpn-reporter.py——随 gateway-app 域方案处置。

### 2.4 新增文件清单（非迁移，实施期落地）
compose/compose.host.yml、compose/.env.example、supervisord-{tailscale,easytier,cloudflared}.conf（取代 gateway supervisord-net.conf 的合一形态）、三份 per 服务 Makefile、ts-check.sh、cf-check.sh、test/*.bats、docs/ 三文档、README.md。

## 3 验收清单

### 3.1 8 脚本迁移核对（逐个勾选）
- [ ] 8 脚本新路径在位，可执行位正确（脚本类 755）。
- [ ] 脚本内相对引用/路径全部指向新落位（同目录调用，零跨目录硬编码）。
- [ ] env 读取键名不变（TS_AUTHKEY / TS_API_KEY / EASYTIER_CONFIG_FILE / CF_EMAIL / CF_API_KEY 等）。
- [ ] ts-check.sh / cf-check.sh 新文件检测项与原 check.sh 对应门逐项对齐。

### 3.2 引用链（零残留口径）
- [ ] gateway-net 树内 solutions/gateway 引用=0（grep 复核：compose / Makefile / supervisord conf / docs）。
- [ ] gateway-net 树内 net-discover / caddy 引用=0（边界纪律——归 app 域）。
- [ ] docs 三文档互相指向正确（design ↔ plan ↔ migration）。
- [ ] gateway 侧退役执行时：全仓对退役文件的消费引用=0（先证后删）。

### 3.3 删除清单（gateway 侧退役——零消费实证后执行）
- [ ] 被迁 8 脚本原文件（§2.1 原路径列）。
- [ ] services/supervisord-net.conf（由三份 per 服务 conf 取代）。
- [ ] gateway.sample.yaml 中已收敛组件键的重复段（保留 gateway 自身其余键）。

### 3.4 回滚
- 拆出期回滚：gateway-net 目录为纯新增，gateway 树零改动——回滚=删 solutions/gateway-net 即恢复原状。
- gateway 侧退役后回滚：git revert 对应退役提交（脚本/编排回位）；runtime 产物零入库，零数据回滚需求。
- 先例：5372e89（gateway-net 首轮实施）经 revert 0c6e863 于 2026-12-31 回退并推送 main，gateway-net 目录恢复原状（与回退前父提交零差异实测）——回滚口径已验证可循。
