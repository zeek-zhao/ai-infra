# gateway-net 迁移指南（migration.md——从 gateway 拆出/路径映射/验收清单）

> v9（2027-01-02，范围收敛轮）：7 脚本迁移映射（第三网络面 setup 脚本移除）+总检规范化命名 gateway-net-check.sh；顶层收敛三文件。
> v8（scripts/ 独立脚本目录轮）：脚本映射改 scripts/ 分类路径。
> v7（需求方五项更新轮）：零 runtime/（产物入单卷 gateway-net-data）、零 .env.example（单源模板）同步进映射与验收。
> 基线=v6：范围收敛后重写，验收三域=脚本迁移、引用链、回滚。

## 1 从 gateway 拆出步骤
1. 建骨架：mkdir solutions/gateway-net（树形=design.md §3；**零 runtime/ 目录**——产物入卷；**顶层零散置脚本**——入 scripts/ 分类目录）。
2. 7 脚本迁移：按 §2 映射表逐个迁移+落位改造（脚本内引用同步改；落点路径 runtime/*→卷内子路径）。
3. 检测拆分：gateway services/check.sh 的 TS 段下沉派生 ts-check.sh（新文件）；ET 段=easytier-check.sh 平移+就绪判据按 toml 匹配固化；原 check.sh 规范化改名 gateway-net-check.sh 入 scripts/check/。
4. compose 重写：两网络服务形态（shared 默认+host override 叠加）；单卷 gateway-net-data+唯一 toml bind ro。
5. Makefile 重写：顶层八目标薄层（一行调用 scripts/ 脚本）+per 服务 Makefile（零逻辑）。
6. 配置改版：gateway.sample.yaml → gateway-net.sample.yaml（单源模板；键收敛 components.{tailscale,easytier}）→ make config 复制 gateway-net.yaml 填写 → env-render 渲染 .env（零 .env.example）。
7. 引用链同步：compose / Makefile / supervisord conf / docs 内 gateway→gateway-net 全量改指（§3.2）。
8. gateway 侧退役：删除清单（§3.3）执行前先零消费实证。

## 2 路径映射表

### 2.1 7 脚本迁移（v8 scripts/ 分类路径）
| # | 原（solutions/gateway/） | 新（solutions/gateway-net/） | 落位改造 |
|---|---|---|---|
| 1 | services/tailscale-setup.py | services/tailscale/tailscale-setup.py | 随服务下沉；引用改同目录；落点改卷子路径 |
| 2 | services/easytier-setup.py | services/easytier/easytier-setup.py | 同上；SAN 按 toml 匹配值 |
| 3 | services/easytier-check.sh | services/easytier/easytier-check.sh | 就绪判据按 toml 匹配固化 |
| 4 | services/env-render.py | scripts/config/env-render.py | 配置渲染类（凭据渲染唯一入口） |
| 5 | services/network-prep.py | scripts/prep/network-prep.py | 网络准备类（三门准备编排）；状态表落卷 |
| 6 | services/network-report.py | scripts/prep/network-report.py | 网络准备类（状态表渲染） |
| 7 | services/check.sh | scripts/check/gateway-net-check.sh | 检测汇总类（原顶层 check.sh 规范化改名 <域>-check.sh）；TS 段下沉派生新文件（ts-check.sh） |

### 2.2 产物与配置映射
| 原 | 新 | 说明 |
|---|---|---|
| gateway.sample.yaml / gateway.yaml | gateway-net.sample.yaml / gateway-net.yaml | 单源模板；键收敛两组件；零 caddy/discover 键 |
| compose/.env.example | （删除——零对应物） | 单源模板形态：sample yaml 逐项注释即变量清单 |
| compose/docker-compose.yml | compose/docker-compose.yml + compose.host.yml + compose.host-override.yml | 双实例形态；shared 默认 |
| runtime/certs-ts | 卷 gateway-net-data 子路径 certs-ts | 零本地 runtime（产物入卷） |
| runtime/shared-conf/easytier/config.toml 中转拷贝 | ${EASYTIER_CONFIG_FILE} 直挂 | 零中转拷贝（挂载跟随变量） |
| runtime/state（tailscaled） | 卷子路径 state | TS 状态持久化维持 |
| runtime/logs、output/reports/vpn | 卷子路径 logs / reports | 产物零落本地目录 |

### 2.3 不迁移清单（归 gateway-app 域或已移除，本方案零涉及）
services/net-discover.py、services/caddy/*.tpl、services/gateway-serve.sh、services/supervisord-app.conf、services/mdns-announce.py、services/route-sync.py、services/selfcheck-reporter.py、services/vpn-reporter.py——随 gateway-app 域方案处置。

### 2.4 新增文件清单（非迁移，实施期落地）
compose/compose.host.yml、compose/compose.host-override.yml、supervisord-{tailscale,easytier}.conf（取代 gateway supervisord-net.conf 的合一形态；独立 socket）、两份 per 服务 Makefile、ts-check.sh、test/*.bats、scripts/orchestrate/{cert-gen,net-up,net-reload}.sh（Makefile 零逻辑包装）、scripts/config/et-toml-derive.py（ET 双实例 toml 派生）、scripts/prep/report-refresh.py（60s 报告页合成循环）、services/entrypoint-net.sh（supervisord 实例引导）、docs/ 五文档、README.md。
（零新增项：runtime/ 目录——产物入卷；compose/.env.example——单源模板；顶层散置脚本——v8 起一律入 scripts/ 分类目录。）

## 3 验收清单

### 3.1 7 脚本迁移核对（逐个勾选）
- [ ] 7 脚本新路径在位，可执行位正确（脚本类 755）。
- [ ] 脚本内相对引用/路径全部指向新落位（同目录调用，零跨目录硬编码；落点=卷子路径零 runtime/ 残留）。
- [ ] env 读取键名不变（TS_AUTHKEY / TS_API_KEY / EASYTIER_CONFIG_FILE 等）。
- [ ] ts-check.sh 新文件检测项与原 check.sh 对应门逐项对齐。
- [ ] 渲染链单源复核：sample → make config → gateway-net.yaml → env-render → .env（零 .env.example 参与）。

### 3.2 引用链（零残留口径）
- [ ] gateway-net 树内 solutions/gateway 引用=0（grep 复核：compose / Makefile / supervisord conf / docs）。
- [ ] gateway-net 树内 net-discover / caddy 引用=0（边界纪律——归 app 域）。
- [ ] gateway-net 树内 runtime/ 目录引用=0（裁撤论证/映射表述除外——目录不得作为落点再现）。
- [ ] gateway-net 树内 .env.example 引用=0（单源模板口径）。
- [ ] Makefile→scripts/ 调用路径全对齐（分类路径 grep 复核，零失效引用）。
- [ ] 顶层散置脚本=0（仅 Makefile/gateway-net.sample.yaml/README.md 三文件——.gitignore 仓库元数据除外）。
- [ ] docs 五文档互相指向正确（design ↔ plan ↔ migration ↔ dual-mode ↔ report-compose）。
- [ ] gateway 侧退役执行时：全仓对退役文件的消费引用=0（先证后删）。

### 3.3 删除清单（gateway 侧退役——零消费实证后执行）
- [ ] 被迁 7 脚本原文件（§2.1 原路径列）。
- [ ] services/supervisord-net.conf（由 per 服务 conf 取代）。
- [ ] gateway.sample.yaml 中已收敛组件键的重复段（保留 gateway 自身其余键）。

### 3.4 回滚
- 拆出期回滚：gateway-net 目录为纯新增，gateway 树零改动——回滚=删 solutions/gateway-net 即恢复原状（卷 gateway-net-data 一并清理——按名过滤删除，禁无过滤全量清理）。
- gateway 侧退役后回滚：git revert 对应退役提交（脚本/编排回位）；卷内产物零入库，零数据回滚需求。
- 先例：5372e89（gateway-net 首轮实施）经需求方裁定强卷移除+方案 A 分支重写（force-with-lease，授权执行）——回退/重写双口径均已实操验证。
