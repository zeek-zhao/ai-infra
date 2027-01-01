# gateway-app 实施计划（plan.md——实施阶段/种子时序链判据/验证矩阵）

> v1（2026-12-31，文档先行轮——本文档零实现代码）：阶段 P1–P6+模板化时序链专节+验证矩阵；形态基准=net 侧 v8。
> v2（2027-01-01，双实例实态对齐轮——仍零实现代码）：对齐 net 侧已实施双实例实态（A=shared/B=host 并发运行）——compose 三件套（host+host-override 叠加层同款）/B 链目标族（若拍板②）/env-render 双实例参数化/验证矩阵补双实例联调项；NET_MODE 收编 net_discover.net_mode。
> 设计/架构见 design.md（消费契约双实例实态 §1.2）；迁移映射见 migration.md。

## 1 实施阶段

| 阶段 | 内容 | 前置 | 完成判据 |
|---|---|---|---|
| P1 结构落地 | solutions/gateway-app 骨架：顶层三文件（Makefile / gateway-app.sample.yaml / README.md）+scripts/（config/render/orchestrate/check 四类）+compose/（三件套：docker-compose.yml+compose.host.yml+compose.host-override.yml——同款 net 双实例叠加形态）+docs/+services/{caddy,discover}/（各含 Makefile+conf+脚本+check+test/）+.gitignore（gateway-app.yaml/compose/.env/.env.host）——**零顶层散置脚本、零 runtime/、零 .env.example** | 本方案（PR 审核过+消费形态拍板②/①/③） | 目录树与 design.md §3 逐项一致 |
| P2 compose | 三件套落地：基础（gateway-net-data :ro+gateway-app-data+唯一 docker.sock ro bind；shared 默认）+compose.host.yml（host 形态）+compose.host-override.yml（B 实例容器名 gateway-app-host/卷名 gateway-app-host-data——同款 net distinct 模式）；A/B 双 .env 渲染口径 | P1 | compose config 校验过（A/B 两形态各验）；挂载清单复核=A=2 卷+1 bind（B 若②同构异名） |
| P3 per 服务 Makefile | services/{caddy,discover}/Makefile（start/reload/stop/restart/check）+顶层 A 链七目标薄层+B 链 *-host 目标族（若拍板②）——每目标一行调用 scripts/ 脚本（双实例参数化脚本） | P2 | 每目标一行调用（零逻辑复核过）；A/B 链目标族与 net 侧同款对齐 |
| P4 检测按服务拆分 | caddy-check / discover-check 各一目标（per 服务 Makefile）；scripts/check/gateway-app-check.sh 总检=容器态+双探针+卷消费态加总（NET_CT_NAME 覆写同款 net——check-host 复用同脚本） | P3 | make check / make check-host 单命令出全量汇总 |
| P5 supervisord 拆分 | supervisord-{caddy,discover}.conf 双实例独立 socket；entrypoint-app.sh 序引导（discover 先起→就绪判据→caddy 后起）；compose entrypoint 挂接；双实例形态（若②）=两容器各自序引导互不相干 | P2 | 单服务重启隔离实测：restart net-discover 零影响 caddy、反向同口径；双实例跨容器零扰动断言（若②） |
| P6 测试下沉+回归 | test/{caddy,discover}-check.bats 下沉双服务目录；bats 回归 | P3–P5 | bats 全绿 |

## 2 关键实施纪律
- Makefile 零逻辑：目标=一行 shell 调用（调用 scripts/ 下脚本）；python 逻辑独立脚本（design.md §4.2）。
- scripts/ 分类纪律：脚本零散落顶层——config/render/orchestrate/check 四类落位（render=app 域渲染类）；总检=scripts/check/gateway-app-check.sh。
- 双实例参数化纪律（对齐 net 实态形态）：env-render/app-up/app-reload/gateway-app-check 一律三参形态 `<yaml> <out> [shared|host]`（总检=NET_CT_NAME 覆写）；B 链目标统一 `*-host` 后缀；B 实例命名=gateway-app-host（容器）+gateway-app-host-data（卷）+gateway-app-host（compose 项目）。
- per 服务独立 supervisord：一服务一 conf 一实例（独立 socket）；禁多服务共 conf。
- 挂载与卷：A=2 卷（gateway-net-data :ro 消费 / gateway-app-data 产物）+唯一 bind=/var/run/docker.sock:ro；B（若②）同构异名（gateway-net-host-data :ro / gateway-app-host-data）；宿主零 runtime/（root 产物入卷）。
- 配置单源模板：sample → make config 副本 → 需求方填写 → env-render 双实例参数化渲染 .env(.host)（零手工编辑零 .env.example）；.env 零凭据键。
- 解耦铁律：零 toml 解析、零 gate_ip 键、零 net 侧 yaml/.env 读取——certs/certs-ts/network-status/EASYTIER_IP 全部卷 :ro 消费（design.md §1.2.2 实态对接表）。
- 条件产物纪律：certs-ts 在场才消费（缺失=TS 门站点不渲染+check 如实报）；shared-conf 预留零消费。
- 镜像制品：gateway-app 镜像归顶层 docker/ 集中目录+GitHub Actions（ci-only）——实施轮按镜像体系需求另立（本方案零 FROM 零 Dockerfile）。

## 3 模板化时序链（种子先行零报错）
一次性时序链，缺一环即拦截报错显式失败（零空配置启动、零缺文件循环刷屏）：
1. 宿主侧 `make env`（B 实例 `make env-host`，若拍板②）：env-render 双实例参数化产出 .env(.host)（NET_MODE←net_discover.net_mode / LAN_PORT / SITE_DOMAIN / DISCOVER_NETWORKS / CADDY_SITES / HOST_LAN_IPS——零凭据键）。
2. `make up`（B：`make up-host`）：compose up gateway-app(-host)（net 双实例实态已并发运行——消费卷产出恒在场；前置校验仍保留拦截）。
3. 容器内 discover 实例先起：起始全量渲染 → 名录（容器条目+宿主条目）落卷。
4. caddy-render：Caddyfile.tmpl+caddy_sites+名录 → 种子 Caddyfile+站点片段落卷（caddy 子路径）；证书 VAR 按消费卷实态解析（certs 恒制备；certs-ts 条件产物——在场才渲染 TS 门官方证书站点）。
5. 在位判据：名录文件非空+种子 Caddyfile 存在且 `caddy validate` 通过——判据不过=entrypoint-app.sh 拦截报错退出（零静默空载）。
6. caddy 实例后起：加载种子配置；运行期 discover 事件触发重渲染+caddy admin API 热加载（零重启）。
- 判据固化：第 5 步判据=discover-check 与 caddy-check 共用的就绪前置（脚本化；test/*.bats 覆盖）。
- 种子刷新纪律：make reload(-host)=重渲染种子后强制重建——渲染产物恒最新，零陈旧配置消费（同 net 侧输出刷新纪律）。
- 双实例形态（②）：两实例时序链互不相干（各自容器各自卷各自 .env）——跨实例零共享零干扰。

## 4 net_discover.net_mode 变量驱动（NET_MODE 收编）
- 键位：gateway-app.yaml `net_discover.net_mode`（net-discover 独立配置项）→ env-render → .env(.host) NET_MODE → compose 形态与消费卷选定。
- 语义：shared=消费实例 A（gateway-net-data 卷）；host=消费实例 B（gateway-net-host-data 卷）。
- 单实例形态（①/③）：net_mode 为实例选择器——切换=改值+make reload（重挂对应卷重渲染）。
- 双实例形态（②）：A 渲染 .env（shared）/B 渲染 .env.host（host）各持己值——实例参数化渲染同款 net env-render.py 形态；渲染脚本对 host 实例强制覆写（同款 net TS_HOSTNAME 强制口径——防同值误配）。
- .env 缺 NET_MODE=up 前置校验拦截（零空形态误判）。

## 5 验证矩阵
| 命令/动作 | 预期 |
|---|---|
| make config | sample 副本生成（单源模板——手编后生效） |
| make env | compose/.env 渲染（零凭据键复核；DISCOVER_NETWORKS/CADDY_SITES 序列化正确；HOST_LAN_IPS 宿主全集） |
| make up（消费卷缺失演练） | 前置校验拦截显式报错（零半启动）——实态下 net 双实例恒在场，此项为守卫验证 |
| make up | 容器起+种子时序链全过+双 supervisord 实例 status 双 RUNNING |
| make check | caddy-check+discover-check+总检全绿汇总（报告落卷） |
| make reload | 配置/条目改后全链重建热生效 |
| make logs | 双服务日志跟随 |
| make down | 容器停（卷产物保留——保留口径实施轮定） |
| certs-ts 条件产物 | A 实例实态 certs-ts 空→TS 门官方证书站点不渲染+check 如实报「未在位」（零猜测零兜底）；在位实例（B）正常渲染 |
| make env-host / up-host（若拍板②） | B 实例独立栈起：容器 gateway-app-host/卷 gateway-app-host-data/消费 gateway-net-host-data :ro |
| make check-host（若拍板②） | B 实例总检全绿（NET_CT_NAME=gateway-app-host 覆写） |
| B 实例三门 200（若拍板②） | LAN（宿主 10.22.67.214）/TS（gateway-host MagicDNS 域名）/ET（10.126.126.12）经 caddy 200 |
| 跨实例干扰断言（若拍板②） | B 实例 restart all → A 实例零扰动（状态表/进程 PID 不变）；反向同口径——同款 net 隔离矩阵测试 |
| 卷隔离断言（若拍板②） | A/B app 各消费各自 net 卷零交叉（挂载清单复核+名录来源实例核对） |
| MODE/net_mode 切换演练（①/③形态） | net_discover.net_mode 改值+reload → 消费卷/形态切换零残留（零文件改写） |
| 单服务重启隔离 | restart net-discover：caddy 零扰动；restart caddy：discover 零扰动 |
| 种子先行（清卷冷起） | 产物卷清空后冷起：种子时序链零报错走通 |
| 新站点条目零改码 | caddy_sites 加条目→make reload→新路由生效（零代码改动） |
| 新容器自动发现 | 配置网络内新容器起→名录更新→按名反代生效（事件触发） |
| 宿主条目反代 | upstream=宿主条目→经宿主出网 IP（实态 10.22.67.214）可达 |
| 卷只读复核 | app 容器对 net 消费卷零写（:ro 挂载+运行期零写回证据） |
| 三门 200 端到端（A） | LAN/TS/ET 经 caddy 三门 200——依赖 net 侧在场（双域联调项，非本方案单方验收口径） |
