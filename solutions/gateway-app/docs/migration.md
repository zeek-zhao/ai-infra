# gateway-app 迁移指南（migration.md——从 gateway 拆出/路径映射/验收清单）

> v1（2026-12-31，文档先行轮）：迁移三主线=caddy 模板收敛模板化 / net-discover 改造 / 渲染链重建；处置三态=收编改造 / 挂起 / 退役。
> 基线=solutions/gateway（origin/main da5bab3 时点单体——v4.3 双容器形态）。
> 前置参照：gateway-net 已先行拆出网络平面（PR #185 口径——其 migration §2.3 不迁移清单即本域资产清单）。

## 1 从 gateway 拆出步骤
1. 建骨架：mkdir solutions/gateway-app（树形=design.md §3；零 runtime/ 目录——产物入卷；顶层零散置脚本——入 scripts/ 分类目录）。
2. caddy 模板收敛：旧单体 12 模板按 §2.1 处置矩阵迁移+收敛为 Caddyfile.tmpl+caddy_sites 条目化（挂起项零迁移）。
3. net-discover 改造：按 §2.2 迁移+三改造（多网络列表配置化 / 宿主条目 / ET toml 中转段剥离）。
4. 渲染链重建：env-render 派生 app 版（零凭据键零 toml 解析）+新增 caddy-render 单点（tmpl+caddy_sites+名录）。
5. supervisord 拆分：supervisord-app.conf 合一形态 → 双 conf 独立 socket（entrypoint-app.sh 序引导）。
6. compose 重写：gateway-app 服务段抽出重写（双卷+唯一 docker.sock ro bind；shared 默认+host override 叠加层）。
7. Makefile 重写：七目标薄层+MODE（证书目标裁撤——证书=net 产出卷消费）。
8. 配置改版：gateway.sample.yaml → gateway-app.sample.yaml（键收敛——§2.3；零组件凭据键）。

## 2 路径映射表

### 2.1 caddy 模板映射（12 tpl 处置矩阵）
| # | 原（solutions/gateway/services/caddy/） | 处置 | 新落位/说明 |
|---|---|---|---|
| 1 | https.caddy.tpl | 收编改造 | 收敛入 scripts/render/Caddyfile.tmpl（门骨架/证书 VAR/站点域 VAR） |
| 2 | baseline.caddy.tpl | 收编改造 | 收敛入 Caddyfile.tmpl 全局块+健康自述兜底站点（homepage 挂起期兜底） |
| 3 | tailscale.caddy.tpl | 收编改造 | caddy_sites 条目化（TS 门站点——tls: ts 官方证书形态） |
| 4 | ts-gate.caddy.tpl | 收编改造 | 同上（「证书在位才渲染」条件语义 → 条目 tls 形态+证书在场判据） |
| 5 | easytier.caddy.tpl | 收编改造 | caddy_sites 条目化（ET 门——EASYTIER_IP 渲染 VAR） |
| 6 | logs.caddy.tpl | 挂起 | 恢复轮评审（本轮零迁移；直出目录随产物卷口径另定） |
| 7 | selfcheck.caddy.tpl | 挂起 | 恢复轮评审（随质检中心族挂起） |
| 8 | vpn.caddy.tpl | 挂起 | 恢复轮评审（VPN 管理页随 vpn-reporter 挂起） |
| 9 | vpn-exit-node.caddy.tpl | 挂起 | 恢复轮评审 |
| 10 | vpn-upstream.caddy.tpl | 挂起 | 恢复轮评审（选型提案未决——原文档口径维持） |
| 11 | cloudflared.caddy.tpl | 挂起 | CF 回源站点非三门口径（LAN/TS/ET）——恢复随双域联调轮评审 |
| 12 | homepage.caddy.tpl | 挂起 | homepage 挂起注记（design.md §1.1）——恢复另轮需求评审 |

### 2.2 脚本与编排映射
| 原 | 处置 | 新落位 | 落位改造 |
|---|---|---|---|
| services/net-discover.py | 收编改造 | services/discover/net-discover.py | 三改造：①网络列表配置化（DISCOVER_NETWORKS——events 过滤与扫描按列表，零硬编码）②宿主条目（HOST_LAN_IPS env → 名录 host 条目）③ET toml 中转段剥离（归 net 域）；内联 Caddyfile 种子剥离（渲染链单点接管） |
| services/env-render.py | 收编改造（派生 app 版） | scripts/config/env-render.py | app 键集：IMAGE/LAN_PORT/NET_MODE/SITE_DOMAIN/DISCOVER_NETWORKS/CADDY_SITES/HOST_LAN_IPS——零 TS/CF 凭据键、零 toml 解析、零 EASYTIER_IP 派生（改卷消费） |
| （无对应——新增） | 新增 | scripts/render/Caddyfile.tmpl + caddy-render.py | 模板化渲染链单点（tmpl+caddy_sites+名录 → 种子+片段） |
| services/gateway-serve.sh | 退役（编排思想收编） | scripts/orchestrate/app-up.sh / app-reload.sh | 旧「本体单进程拉起」升级为种子时序链+序引导 |
| services/supervisord-app.conf | 退役（拆分取代） | services/{caddy,discover}/supervisord-{caddy,discover}.conf + services/entrypoint-app.sh | 合一 conf → 双实例独立 socket（单服务重启隔离） |
| services/route-sync.py | 退役（职能并入） | —（并入 net-discover 名录） | 单发现器纪律：标签动态轨职能并入名录渲染（静态/动态双轨保留——动态轨=discover 反代段） |
| services/check.sh（app 段） | 收编改造 | scripts/check/gateway-app-check.sh + services/{caddy,discover}/*-check.sh | 检测按服务拆分+总检规范化命名 <域>-check.sh |
| services/entrypoint.sh（app 段） | 退役（取代） | services/entrypoint-app.sh（新增） | app 段序引导重写（net 段归 net 域零涉及） |
| services/selfcheck-reporter.py | 挂起 | — | 质检中心族随直出站点挂起（恢复轮另评） |
| services/vpn-reporter.py | 挂起 | — | 随 VPN 管理页挂起 |
| services/mdns-announce.py | 挂起 | — | mDNS 广播非本轮范围（恢复轮另评） |
| services/homepage/services.yaml.tpl | 挂起 | — | homepage 挂起注记（design.md §1.1） |
| 仓库级 scripts/gw-yaml-to-vars.py | 零涉及 | — | gateway.yaml 语义键映射——app 键集独立后不消费（零改动零引用） |

### 2.3 配置与产物映射
| 原（gateway.sample.yaml） | 新（gateway-app.sample.yaml）处置 |
|---|---|
| image | 保留改制品（gateway-app:stable——CI 构建唯一通道；Dockerfile 实施轮归 docker/ 集中目录另立） |
| https_host_port | 保留（→ .env LAN_PORT） |
| components.tailscale/easytier/cloudflared | 裁撤（零对应——凭据与组网键归 gateway-net.sample.yaml；app 零凭据键） |
| mdns | 挂起（随 mdns-announce） |
| puid/pgid | 裁撤（root 产物入卷——零宿主路径权限归一需求，零 chown sweep） |
| filebrowser_root | 挂起（devbox 反代恢复轮以普通 caddy_sites upstream 条目形态另评） |
| tls_cert/tls_key | 裁撤改渲染 VAR（卷 :ro 消费路径——零 yaml 键） |
| network | 裁撤改 discover.networks 列表键（单网络 → 配置化列表） |
| site_domain | 保留（→ .env SITE_DOMAIN） |
| （新增） | NET_MODE / discover.networks / discover.host_entries / caddy_sites / homepage 挂起注记段（design.md §5.1） |

产物映射：
| 原 | 新 | 说明 |
|---|---|---|
| runtime/certs（certgen 门证书） | 卷 gateway-net-data 子路径 certs | net 侧产出——app 零 certgen 调用 |
| runtime/certs-ts（TS 官方证书） | 卷子路径 certs-ts | 同上 |
| runtime/shared-conf/caddy（渲染产物） | 卷 gateway-app-data 子路径 caddy | 渲染链重建产物入 app 产物卷 |
| runtime/homepage | 零迁移（挂起） | 恢复轮另评 |
| registry.json（发现名录） | 卷 gateway-app-data 子路径 | 名录唯一事实源=discover |
| 宿主 bind 挂载（services/输出/logs 等） | 双卷+唯一 docker.sock ro bind | 零 bind 或最小纪律（design.md §4.3） |

### 2.4 不迁移清单（归 net 域，本方案零涉及）
tailscale-setup.py / easytier-setup.py / cloudflared-setup.py / easytier-check.sh / network-prep.py / network-report.py / ts-magicdns-guide.md / supervisord-net.conf / TS 与 CF 凭据键——net 侧迁移清单已收编（PR #185 口径），本域零引用零复制。

### 2.5 新增文件清单（非迁移——实施期落地）
scripts/render/{Caddyfile.tmpl,caddy-render.py}、scripts/orchestrate/{app-up.sh,app-reload.sh}、scripts/check/gateway-app-check.sh、scripts/config/env-render.py（app 版派生）、services/entrypoint-app.sh、services/{caddy,discover}/supervisord-{caddy,discover}.conf、services/{caddy,discover}/*-check.sh、services/{caddy,discover}/test/*.bats、compose/{docker-compose.yml,compose.host.yml}、.gitignore、docs/ 三文档、README.md、gateway-app.sample.yaml。
（零新增项：runtime/ 目录——产物入卷；compose/.env.example——单源模板；顶层散置脚本——scripts/ 分类；Dockerfile——docker/ 集中目录+CI，镜像体系实施轮另立。）

## 3 验收清单

### 3.1 迁移核对（逐项勾选）
- [ ] §2.1 12 模板处置逐项核对（收编 5 / 挂起 7——与矩阵一致；挂起项零文件零引用残留）。
- [ ] §2.2 脚本处置逐项核对（收编/挂起/退役三态与矩阵一致；退役项原文件待 gateway 侧退役清单统一处置）。
- [ ] net-discover 三改造逐项验收：①多网络 events 过滤与扫描按 DISCOVER_NETWORKS（加网络即生效断言）②名录含宿主条目（HOST_LAN_IPS 全集断言）③ET toml 中转零残留（grep 复核）。
- [ ] 渲染链单点复核：sample → make config → gateway-app.yaml → env-render → .env → caddy-render 种子 → caddy 加载（零旁路零手工 Caddyfile 编辑）。
- [ ] 证书消费链复核：certs/certs-ts 全部卷 :ro 消费（零 certgen 调用零本地证书路径）。

### 3.2 引用链（零残留口径）
- [ ] gateway-app 树内 solutions/gateway 引用=0（grep 复核：compose/Makefile/conf/docs）。
- [ ] gateway-app 树内 net 域凭据键引用=0（TS_AUTHKEY / TS_API_KEY / CF_EMAIL / CF_API_KEY / EASYTIER_CONFIG_FILE——解耦铁律）。
- [ ] gateway-app 树内 toml 解析/gate_ip 引用=0（EASYTIER_IP 一律卷消费）。
- [ ] runtime/ 引用=0（裁撤论证/映射表述除外——目录不得作为落点再现）。
- [ ] .env.example 引用=0；顶层散置脚本=0（仅顶层三文件——.gitignore 仓库元数据除外）。
- [ ] 域内禁词自查=0（黑名单三词全树 grep 复核——词面见 PR 审核说明）。
- [ ] docs 三文档互相指向正确（design ↔ plan ↔ migration）；README 命令表与 Makefile 目标一一对应。
- [ ] gateway 侧退役执行时（gateway-app 落地替换单体）：被收编/退役原文件全仓消费引用=0（先证后删）。

### 3.3 删除清单（gateway 侧退役——零消费实证后执行，实施轮另议）
- [ ] 被收编/退役原文件（§2.1/§2.2 原路径列——单体被 gateway-app+gateway-net 双域完整替代后）。
- [ ] services/supervisord-app.conf（由双 conf 取代）。
- [ ] gateway.sample.yaml 中 app 域键段（image/端口/证书路径/network/site_domain 等——保留 net 域组件键直至 net 侧退役清单口径统一）。

### 3.4 回滚
- 拆出期回滚：gateway-app 目录为纯新增，gateway 树零改动——回滚=按名删除 solutions/gateway-app 即恢复原状（卷 gateway-app-data 一并清理——按名过滤删除，禁无过滤全量清理）。
- gateway 侧退役后回滚：git revert 对应退役提交（脚本/编排回位）；卷内产物零入库，零数据回滚需求。
- 先例：5372e89（gateway-net 首轮实施）经需求方裁定强卷移除+分支重写（force-with-lease，授权执行）——回退/重写双口径均已实操验证。
