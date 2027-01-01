# gateway-app 迁移指南（migration.md——从 gateway 拆出/路径映射/与 net 零重叠核验/验收清单）

> v1（2026-12-31，文档先行轮）：迁移三主线=caddy 模板收敛模板化 / net-discover 改造 / 渲染链重建；处置三态=收编改造 / 挂起 / 退役。
> v2（2027-01-01，双实例实态对齐轮）：拆出映射对齐 net 侧已实施交付实态（compose 三件套/Makefile 双链/双实例参数化 env-render/et-toml-derive——形态模板零复制）；新增 §3.2 与 net 域零重叠边界核验（双实例对双实例名称空间/脚本零复制/docker.sock 互补）。
> 基线=solutions/gateway（origin/main da5bab3 时点单体——v4.3 双容器形态）。
> 前置参照：gateway-net 已先行拆出网络平面并双实例并发运行（PR #185 分支实态——其 migration §2.3 不迁移清单即本域资产清单）。

## 1 从 gateway 拆出步骤
1. 建骨架：mkdir solutions/gateway-app（树形=design.md §3；零 runtime/ 目录——产物入卷；顶层零散置脚本——入 scripts/ 分类目录）。
2. caddy 模板收敛：旧单体 12 模板按 §2.1 处置矩阵迁移+收敛为 Caddyfile.tmpl+caddy_sites 条目化（挂起项零迁移）。
3. net-discover 改造：按 §2.2 迁移+三改造（多网络列表配置化 / 宿主条目 / ET toml 中转段剥离——ET 派生链已归 net 域 et-toml-derive 实态交付，app 零涉及）。
4. 渲染链重建：env-render 派生 app 版（双实例参数化三参形态——同款 net env-render.py 用法形态，零代码复制；零凭据键零 toml 解析）+新增 caddy-render 单点（tmpl+caddy_sites+名录）。
5. supervisord 拆分：supervisord-app.conf 合一形态 → 双 conf 独立 socket（entrypoint-app.sh 序引导）。
6. compose 重写：gateway-app 服务段抽出重写——三件套形态对齐 net 实态交付（基础+compose.host.yml+compose.host-override.yml；双卷+唯一 docker.sock ro bind；B 实例 distinct 命名同款模式）。
7. Makefile 重写：A 链七目标薄层+B 链 *-host 目标族（②定稿——目标族清单对齐 net 双链实态：env-host/up-host/reload-host/down-host/logs-host/check-host；证书目标裁撤——证书=net 产出卷消费）。
8. 配置改版：gateway.sample.yaml → gateway-app.sample.yaml（键收敛——§2.3；零组件凭据键；NET_MODE 收编 net_discover.net_mode）。

## 2 路径映射表

### 2.1 caddy 模板映射（12 tpl 处置矩阵）
| # | 原（solutions/gateway/services/caddy/） | 处置 | 新落位/说明 |
|---|---|---|---|
| 1 | https.caddy.tpl | 收编改造 | 收敛入 scripts/render/Caddyfile.tmpl（门骨架/证书 VAR/站点域 VAR） |
| 2 | baseline.caddy.tpl | 收编改造 | 收敛入 Caddyfile.tmpl 全局块+健康自述兜底站点（homepage 挂起期兜底） |
| 3 | tailscale.caddy.tpl | 收编改造 | caddy_sites 条目化（TS 门站点——tls: ts 官方证书形态；双实例各自 MagicDNS 域名） |
| 4 | ts-gate.caddy.tpl | 收编改造 | 同上（「证书在位才渲染」条件语义 → 条目 tls 形态+certs-ts 条件产物判据——实态 A 卷空=不渲染如实报） |
| 5 | easytier.caddy.tpl | 收编改造 | caddy_sites 条目化（ET 门——ET IP 经消费卷双源解析：状态表 url/证书 SAN；零 toml 解析） |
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
| services/net-discover.py | 收编改造 | services/discover/net-discover.py | 三改造：①网络列表配置化（DISCOVER_NETWORKS——events 过滤与扫描按列表，实态默认 [ai-infra-net, gateway-net_default]，零硬编码）②宿主条目（HOST_LAN_IPS env → 名录 host 条目）③ET toml 中转段剥离（归 net 域——实态 et-toml-derive 交付，app 零涉及）；内联 Caddyfile 种子剥离（渲染链单点接管） |
| services/env-render.py | 收编改造（派生 app 版） | scripts/config/env-render.py | app 键集：IMAGE/LAN_PORT/NET_MODE(←net_discover.net_mode)/SITE_DOMAIN/DISCOVER_NETWORKS/CADDY_SITES/HOST_LAN_IPS——零 TS/CF 凭据键、零 toml 解析、零 EASYTIER_IP 派生（改卷双源消费）；**双实例参数化三参形态（同款 net env-render.py 用法——零代码复制）**：host 实例渲染 .env.host+强制覆写 |
| （无对应——新增） | 新增 | scripts/render/Caddyfile.tmpl + caddy-render.py | 模板化渲染链单点（tmpl+caddy_sites+名录 → 种子+片段） |
| services/gateway-serve.sh | 退役（编排思想收编） | scripts/orchestrate/app-up.sh / app-reload.sh（双实例参数化） | 旧「本体单进程拉起」升级为种子时序链+序引导；B 链经实例参数复用同脚本（同款 net net-up.sh 双实例形态） |
| services/supervisord-app.conf | 退役（拆分取代） | services/{caddy,discover}/supervisord-{caddy,discover}.conf + services/entrypoint-app.sh | 合一 conf → 双实例独立 socket（单服务重启隔离） |
| services/route-sync.py | 退役（职能并入） | —（并入 net-discover 名录） | 单发现器纪律：标签动态轨职能并入名录渲染（静态/动态双轨保留——动态轨=discover 反代段） |
| services/check.sh（app 段） | 收编改造 | scripts/check/gateway-app-check.sh + services/{caddy,discover}/*-check.sh | 检测按服务拆分+总检规范化命名 <域>-check.sh；NET_CT_NAME 覆写同款 net（check-host 复用同脚本） |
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
| https_host_port | 保留（→ .env(.host) LAN_PORT） |
| components.tailscale/easytier/cloudflared | 裁撤（零对应——凭据与组网键归 gateway-net.sample.yaml 实态交付；app 零凭据键） |
| mdns | 挂起（随 mdns-announce） |
| puid/pgid | 裁撤（root 产物入卷——零宿主路径权限归一需求，零 chown sweep） |
| filebrowser_root | 挂起（devbox 反代恢复轮以普通 caddy_sites upstream 条目形态另评） |
| tls_cert/tls_key | 裁撤改渲染 VAR（消费卷 :ro 路径——零 yaml 键；certs/certs-ts 实态子路径见 design.md §1.2.2） |
| network（单值） | 裁撤改 net_discover.networks 列表键（实态默认 [ai-infra-net, gateway-net_default]） |
| site_domain | 保留（→ .env(.host) SITE_DOMAIN） |
| （新增） | net_discover.net_mode（NET_MODE 收编——shared=消费实例 A/host=消费实例 B）/net_discover.host_entries/caddy_sites/homepage 挂起注记段 |

产物映射：
| 原 | 新 | 说明 |
|---|---|---|
| runtime/certs（certgen 门证书） | net 卷子路径 certs（实态 gateway-net.crt/key——SAN=LAN 10.22.67.214+ET toml 驱动 .11/.12） | net 侧 cert-gen.sh 双实例实态交付——app 零 certgen 调用 |
| runtime/certs-ts（TS 官方证书） | net 卷子路径 certs-ts（实态：B 卷在位/A 卷空——条件产物纪律） | 同上 |
| runtime/shared-conf/caddy（渲染产物） | app 产物卷子路径 caddy（A=gateway-app-data/B=gateway-app-host-data 若②） | 渲染链重建产物入 app 产物卷；net 卷 shared-conf 实态零写入物——不作消费依据 |
| runtime/homepage | 零迁移（挂起） | 恢复轮另评 |
| registry.json（发现名录） | app 产物卷子路径（A/B 各自独立——零共享） | 名录唯一事实源=各实例 discover |
| 宿主 bind 挂载（services/输出/logs 等） | 消费卷 :ro+产物卷+唯一 docker.sock ro bind | 零 bind 或最小纪律（design.md §4.3） |

### 2.4 不迁移清单（归 net 域，本方案零涉及）
- 凭据与组网键族：TS_AUTHKEY / TS_API_KEY / CF_EMAIL / CF_API_KEY / EASYTIER_CONFIG_FILE（app 零凭据键——解耦铁律）。
- net 侧已交付脚本族（实态零复制零引用）：tailscale-setup.py / easytier-setup.py / cloudflared-setup.py / easytier-check.sh / network-prep.py / network-report.py / ts-check.sh / cf-check.sh / ts-magicdns-guide.md / entrypoint-net.sh / supervisord-{tailscale,easytier,cloudflared}.conf。
- net 侧编排与派生族（实态零复制——形态模板仅作对齐参照）：et-toml-derive.py / cert-gen.sh / net-up.sh / net-reload.sh / gateway-net-check.sh。
- compose 基础设施：gateway-net-data / gateway-net-host-data 卷（app 只 :ro 消费）；gateway-net / gateway-net-host 容器与项目名。

### 2.5 新增文件清单（非迁移——实施期落地）
scripts/render/{Caddyfile.tmpl,caddy-render.py,net-page.tmpl,net-page-render.py}、scripts/orchestrate/{app-up.sh,app-reload.sh}（双实例参数化）、scripts/check/gateway-app-check.sh、scripts/config/env-render.py（app 版双实例参数化派生）、services/entrypoint-app.sh、services/{caddy,discover}/supervisord-{caddy,discover}.conf、services/{caddy,discover}/*-check.sh、services/{caddy,discover}/test/*.bats、compose/{docker-compose.yml,compose.host.yml,compose.host-override.yml}、.gitignore、docs/ 三文档、README.md、gateway-app.sample.yaml。
（零新增项：runtime/ 目录——产物入卷；compose/.env.example——单源模板；顶层散置脚本——scripts/ 分类；Dockerfile——docker/ 集中目录+CI，镜像体系实施轮另立。）

## 3 验收清单

### 3.1 迁移核对（逐项勾选）
- [ ] §2.1 12 模板处置逐项核对（收编 5 / 挂起 7——与矩阵一致；挂起项零文件零引用残留）。
- [ ] §2.2 脚本处置逐项核对（收编/挂起/退役三态与矩阵一致；退役项原文件待 gateway 侧退役清单统一处置）。
- [ ] net-discover 三改造逐项验收：①多网络 events 过滤与扫描按 DISCOVER_NETWORKS（实态网络清单断言；加网络即生效）②名录含宿主条目（HOST_LAN_IPS 全集断言）③ET toml 中转零残留（grep 复核——ET 派生链归 net 域实态交付）。
- [ ] 渲染链单点复核：sample → make config → gateway-app.yaml → env-render（双实例参数化）→ .env(.host) → caddy-render 种子 → caddy 加载（零旁路零手工 Caddyfile 编辑）。
- [ ] 证书消费链复核：certs/certs-ts 全部消费卷 :ro 消费（零 certgen 调用零本地证书路径零 toml 解析）；certs-ts 条件产物判据如实报。

### 3.2 引用链（零残留口径）+与 net 域零重叠边界核验
- [ ] gateway-app 树内 solutions/gateway 引用=0（grep 复核：compose/Makefile/conf/docs）。
- [ ] gateway-app 树内 net 域凭据键引用=0（TS_AUTHKEY / TS_API_KEY / CF_EMAIL / CF_API_KEY / EASYTIER_CONFIG_FILE——解耦铁律）。
- [ ] gateway-app 树内 toml 解析/gate_ip 引用=0（EASYTIER_IP 一律卷双源消费）。
- [ ] runtime/ 引用=0（裁撤论证/映射表述除外——目录不得作为落点再现）。
- [ ] .env.example 引用=0；顶层散置脚本=0（仅顶层三文件——.gitignore 仓库元数据除外）。
- [ ] 域内禁词自查=0（黑名单三词全树 grep 复核——词面见 PR 审核说明）。
- [ ] docs 三文档互相指向正确（design ↔ plan ↔ migration）；README 命令表与 Makefile 目标一一对应（A 链+B 链）。
- [ ] **与 net 域零重叠核验（双实例对双实例）**：①名称空间全 distinct——容器 gateway-app(-host)/卷 gateway-app-data(-host-data)/compose 项目 gateway-app(-host) 与 net 侧 gateway-net* 零同名（grep+docker 资源清单复核）②net 侧脚本族零复制零引用（§2.4 清单逐项 diff/grep 复核——仅形态对齐零代码复制）③docker.sock 互补——net 实态零挂载（dual-mode 矩阵口径）/app 唯一 bind :ro ④消费卷单向——app 对 gateway-net-data(-host-data) 仅 :ro 挂载零写回（compose 挂载清单复核）。
- [ ] gateway 侧退役执行时（gateway-app 落地替换单体）：被收编/退役原文件全仓消费引用=0（先证后删）。

### 3.3 删除清单（gateway 侧退役——零消费实证后执行，实施轮另议）
- [ ] 被收编/退役原文件（§2.1/§2.2 原路径列——单体被 gateway-app+gateway-net 双域完整替代后）。
- [ ] services/supervisord-app.conf（由双 conf 取代）。
- [ ] gateway.sample.yaml 中 app 域键段（image/端口/证书路径/network/site_domain 等——保留 net 域组件键直至 net 侧退役清单口径统一）。

### 3.4 回滚
- 拆出期回滚：gateway-app 目录为纯新增，gateway 树零改动——回滚=按名删除 solutions/gateway-app 即恢复原状（卷 gateway-app-data(-host-data) 一并清理——按名过滤删除，禁无过滤全量清理）。
- gateway 侧退役后回滚：git revert 对应退役提交（脚本/编排回位）；卷内产物零入库，零数据回滚需求。
- net 域运行栈零触碰承诺：本域实施/回滚全程零操作 gateway-net(-host) 容器/卷/compose 项目（消费只读挂载随 app 容器生命周期，down 仅卸 app 侧）。
- 先例：5372e89（gateway-net 首轮实施）经需求方裁定强卷移除+分支重写（force-with-lease，授权执行）——回退/重写双口径均已实操验证。
