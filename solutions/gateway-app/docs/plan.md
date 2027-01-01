# gateway-app 实施计划（plan.md——实施阶段/种子时序链判据/验证矩阵）

> v1（2026-12-31，文档先行轮——本文档零实现代码）：阶段+模板化时序链专节+验证矩阵。
> v2（2027-01-01，双实例实态对齐轮）：对齐 net 侧双实例实态——compose 三件套/B 链目标族/env-render 双实例参数化/验证矩阵补双实例联调项。
> v3（2027-01-01，消费形态②定稿+NET 状态页面轮——仍零实现代码）：**消费形态②双实例镜像经需求方拍板定稿**（design.md §1.2.3）——全文按②口径无条件语；阶段重排 **P1–P7**（P7=NET 状态页面——新增需求，设计章见 design.md §1.5）；验证矩阵=双实例联调 6 项+NET 页面断言项+三门 200 联调（net 双栈在场）。
> 设计/架构见 design.md；迁移映射见 migration.md。流程口径=本 PR 计划经需求方审通过后实施轮同 PR 派发（不新开不合 main）——做好跑起来供需求方远程验收。

## 1 实施阶段（②双实例镜像定稿——A 链+B 链全量）

| 阶段 | 内容 | 前置 | 完成判据 |
|---|---|---|---|
| P1 结构落地 | solutions/gateway-app 骨架：顶层三件（Makefile / gateway-app.sample.yaml / README.md）+scripts/（config/render/orchestrate/check 四类——render 含 Caddyfile.tmpl/caddy-render.py/net-page.tmpl/net-page-render.py）+compose/（三件套）+services/{caddy,discover}/（各含 Makefile+conf+脚本+check+test/）+.gitignore（gateway-app.yaml/compose/.env/.env.host）——**零顶层散置脚本、零 runtime/、零 .env.example** | 本 PR 计划需求方审通过 | 目录树与 design.md §3 逐项一致 |
| P2 compose 三件套 | docker-compose.yml（shared 基座：**network_mode container:gateway-net 共享主实例栈——TS/ET 门直达**；gateway-net-data :ro+gateway-app-data+唯一 docker.sock ro bind）+compose.host.yml（host override）+compose.host-override.yml（B 实例容器 gateway-app-host/卷 gateway-app-host-data distinct——同款 net 模式）；A/B 双 .env 渲染口径 | P1 | compose config 校验过（A/B 两形态各验）；挂载清单复核=A/B 各 2 卷+1 bind |
| P3 per 服务 Makefile+B 链目标族 | services/{caddy,discover}/Makefile（start/reload/stop/restart/check）+顶层 A 链七目标（config/env/up/check/reload/down/logs）+B 链 *-host 目标族（env-host/up-host/reload-host/down-host/logs-host/check-host）——每目标一行调用 scripts/ 脚本（双实例参数化） | P2 | 每目标一行调用（零逻辑复核过）；A/B 链目标族与 net 侧双链同款对齐 |
| P4 检测拆分 | caddy-check / discover-check 各一目标（per 服务 Makefile；caddy-check 含 /net 页面可达断言；discover-check 含页面产物新鲜度）；scripts/check/gateway-app-check.sh 总检=容器态+双探针+卷消费态加总（NET_CT_NAME 覆写同款 net——check-host 复用同脚本） | P3 | make check / make check-host 单命令出全量汇总 |
| P5 supervisord 双实例拆分 | supervisord-{caddy,discover}.conf 双实例独立 socket；entrypoint-app.sh 序引导（discover 先起→就绪判据→caddy 后起）；compose entrypoint 挂接；A/B 两容器各自序引导互不相干 | P2 | 单服务重启隔离实测：restart net-discover 零影响 caddy、反向同口径；跨实例零扰动断言（A/B） |
| P6 测试下沉 | test/{caddy,discover}-check.bats 下沉双服务目录；bats 回归 | P3–P5 | bats 全绿 |
| P7 NET 状态页面 | net-page.tmpl+net-page-render.py（design.md §1.5 设计落地）：/net/* 静态条目自动注入（net_discover.net_page=true）+页面区块（门状态/TS 节点/ET/网络清单/名录明细/页脚实例标注）+更新机制（启动全量+事件触发+周期兜底 60s+原子替换）+双实例各自页面 | P4–P5 | /net/ 200+区块与数据源一致断言（§5 矩阵 NET 页面项全绿） |

- 证书目标裁撤说明：A/B 链均零 certs 目标——证书=net 侧 cert-gen 双实例实态交付，app 消费卷 :ro 只读。

## 2 关键实施纪律
- Makefile 零逻辑：目标=一行 shell 调用（调用 scripts/ 下脚本）；python 逻辑独立脚本（design.md §4.2）。
- scripts/ 分类纪律：脚本零散落顶层——config/render/orchestrate/check 四类落位（render=app 域渲染类：Caddyfile 渲染+NET 页面渲染）；总检=scripts/check/gateway-app-check.sh。
- 双实例参数化纪律（②定稿；对齐 net 实态形态）：env-render/app-up/app-reload/gateway-app-check 一律三参形态 `<yaml> <out> [shared|host]`（总检=NET_CT_NAME 覆写）；B 链目标统一 `*-host` 后缀；B 实例命名=gateway-app-host（容器/compose 项目）+gateway-app-host-data（产物卷）。
- per 服务独立 supervisord：一服务一 conf 一实例（独立 socket）；禁多服务共 conf。
- 挂载与卷：A/B 各=消费卷 :ro（gateway-net-data / gateway-net-host-data）+产物卷（gateway-app-data / gateway-app-host-data）+唯一 bind=/var/run/docker.sock:ro；宿主零 runtime/（root 产物入卷）。
- 配置单源模板：sample → make config 副本 → 需求方填写 → env-render 双实例参数化渲染 .env(.host)（零手工编辑零 .env.example）；.env 零凭据键。
- 解耦铁律：零 toml 解析、零 gate_ip 键、零 net 侧 yaml/.env 读取——certs/certs-ts/network-status/EASYTIER_IP 全部卷 :ro 消费（design.md §1.2.2 实态对接表）。
- 条件产物纪律：certs-ts 在场才消费（缺失=TS 门站点不渲染+check 如实报）；shared-conf 预留零消费。
- NET 页面纪律：静态直出零组件零端口（design.md §1.5 选型定案）；页面刷新零 reload（仅反代段变化热加载）；产物原子替换（tmp+rename 零半页态）；双实例页面互不共享（各自消费卷+各自名录）。
- 镜像制品：gateway-app 镜像归顶层 docker/ 集中目录+GitHub Actions（ci-only）——实施轮按镜像体系需求另立（本方案零 FROM 零 Dockerfile）。
- 流程纪律：本 PR（#187）计划经需求方审通过后实施轮同 PR 派发——不新开分支不合 main；做好跑起来供需求方远程验收（双实例三门 200+NET 页面为远程验收主口径）。

## 3 模板化时序链（种子先行零报错——含 NET 页面）
一次性时序链，缺一环即拦截报错显式失败（零空配置启动、零缺文件循环刷屏）：
1. 宿主侧 `make env`（B 实例 `make env-host`）：env-render 双实例参数化产出 .env(.host)（NET_MODE←net_discover.net_mode / LAN_PORT / SITE_DOMAIN / DISCOVER_NETWORKS / CADDY_SITES / HOST_LAN_IPS / NET_PAGE / NET_PAGE_REFRESH——零凭据键）。
2. `make up`（B：`make up-host`）：compose up gateway-app(-host)（net 双实例实态已并发运行——消费卷产出恒在场；前置校验仍保留拦截）。
3. 容器内 discover 实例先起：起始全量渲染 → 名录（容器条目+宿主条目）+反代段+**NET 页面首版**（消费卷状态表已读）落卷。
4. caddy-render：Caddyfile.tmpl+caddy_sites（含 /net/* 静态条目自动注入）+名录 → 种子 Caddyfile+站点片段落卷（caddy 子路径）；证书 VAR 按消费卷实态解析（certs 恒制备；certs-ts 条件产物——在场才渲染 TS 门官方证书站点）。
5. 在位判据：名录文件非空+种子 Caddyfile 存在且 `caddy validate` 通过+**NET 页面 index.html 在位且非空**——判据不过=entrypoint-app.sh 拦截报错退出（零静默空载）。
6. caddy 实例后起：加载种子配置；运行期 discover 事件触发重渲染（名录变化→admin API 热加载；页面变化→静态原子替换零 reload）+周期兜底渲染页面（page_refresh_seconds 缺省 60s）。
- 判据固化：第 5 步判据=discover-check 与 caddy-check 共用的就绪前置（脚本化；test/*.bats 覆盖）。
- 种子刷新纪律：make reload(-host)=重渲染种子后强制重建——渲染产物恒最新，零陈旧配置消费（同 net 侧输出刷新纪律）。
- 双实例形态（②定稿）：两实例时序链互不相干（各自容器各自卷各自 .env）——跨实例零共享零干扰。

## 4 net_discover.net_mode 变量驱动（NET_MODE 收编）
- 键位：gateway-app.yaml `net_discover.net_mode`（net-discover 独立配置项）→ env-render → .env(.host) NET_MODE → compose 形态与消费卷选定。
- 语义（②定稿）：A 实例渲染 .env=shared（消费 gateway-net-data 卷）/B 实例渲染 .env.host=host（消费 gateway-net-host-data 卷）——渲染器 host 强制覆写（同款 net TS_HOSTNAME 强制口径——防同值误配）。
- .env 缺 NET_MODE=up 前置校验拦截（零空形态误判）。
- NET 页面键族：net_discover.net_page（缺省 true）→ .env NET_PAGE；net_discover.page_refresh_seconds（缺省 60）→ .env NET_PAGE_REFRESH。

## 5 验证矩阵（双实例联调 6 项+NET 页面断言项+三门 200 联调）
| 命令/动作 | 预期 |
|---|---|
| make config | sample 副本生成（单源模板——手编后生效） |
| make env | compose/.env 渲染（零凭据键复核；DISCOVER_NETWORKS/CADDY_SITES 序列化正确；HOST_LAN_IPS 宿主全集） |
| make up（消费卷缺失演练） | 前置校验拦截显式报错（零半启动）——实态下 net 双实例恒在场，此项为守卫验证 |
| make up | 容器起+种子时序链全过（含 NET 页面首版）+双 supervisord 实例 status 双 RUNNING |
| make check | caddy-check+discover-check+总检全绿汇总（报告落卷） |
| make reload | 配置/条目改后全链重建热生效 |
| make logs | 双服务日志跟随 |
| make down | 容器停（卷产物保留——保留口径实施轮定） |
| certs-ts 条件产物 | A 实例实态 certs-ts 空→TS 门官方证书站点不渲染+check 如实报「未在位」（零猜测零兜底）；在位实例（B）正常渲染 |
| 【双实例联调 1】make env-host / up-host | B 实例独立栈起：容器 gateway-app-host/卷 gateway-app-host-data/消费 gateway-net-host-data :ro |
| 【双实例联调 2】make check-host | B 实例总检全绿（NET_CT_NAME=gateway-app-host 覆写） |
| 【双实例联调 3】B 实例三门 200 | LAN（宿主 10.22.67.214）/TS（gateway-host MagicDNS 域名）/ET（10.126.126.12）经 caddy 200 |
| 【双实例联调 4】跨实例干扰断言 | B 实例 restart all → A 实例零扰动（状态表/进程 PID 不变）；反向同口径——同款 net 隔离矩阵测试 |
| 【双实例联调 5】卷隔离断言 | A/B app 各消费各自 net 卷零交叉（挂载清单复核+名录来源实例核对） |
| 【双实例联调 6】双实例页面隔离 | /net/ 页面（A 与 B）各自呈现各自消费卷状态表+各自名录+页脚实例标注（A=shared / B=host）零交叉 |
| 【NET 页面 1】/net/ 可达 | caddy /net/ 200（A 经端口映射 / B 宿主栈直达）——caddy-check 内置断言 |
| 【NET 页面 2】门状态区块一致 | 页面门状态行=消费卷 network-status.json 逐门一致（gate/status/url 三键断言；url 渲染为链接） |
| 【NET 页面 3】名录明细一致 | 页面名录行=registry.json 一致（逐网络容器行数+宿主条目行在页——HOST_LAN_IPS 全集） |
| 【NET 页面 4】TS/ET 区块 | TS 节点（gateway / gateway-host MagicDNS 名）与 ET IP（10.126.126.11 / .12——状态表 url 源）区块正确呈现 |
| 【NET 页面 5】事件触发刷新 | 配置网络内新容器起→名录更新→页面名录区块同步更新（时间戳刷新断言） |
| 【NET 页面 6】周期兜底刷新 | 页面刷新周期（60s 缺省）到期→页面重渲染（消费卷状态表更新被兜底同步） |
| 【NET 页面 7】静态刷新零 reload | 页面更新全程 caddy admin 零 load 调用（静态文件替换即时生效——渲染链日志断言） |
| 【NET 页面 8】原子替换 | 渲染期间页面恒完整可访问（tmp+rename——无半页态断言） |
| 单服务重启隔离 | restart net-discover：caddy 零扰动；restart caddy：discover 零扰动 |
| 种子先行（清卷冷起） | 产物卷清空后冷起：种子时序链零报错走通（含 NET 页面首版） |
| 新站点条目零改码 | caddy_sites 加条目→make reload→新路由生效（零代码改动） |
| 新容器自动发现 | 配置网络内新容器起→名录更新→按名反代生效（事件触发） |
| 宿主条目反代 | upstream=宿主条目→经宿主出网 IP（实态 10.22.67.214）可达 |
| 卷只读复核 | app 容器对 net 消费卷零写（:ro 挂载+运行期零写回证据） |
| 三门 200 端到端（A） | TS（gateway 域名——共享栈 100.x 直达）/ET（10.126.126.11）/LAN（栈内 443+8000；宿主经 gateway-net 容器 IP 辅助入口）经 caddy 200——net 双栈在场（双域联调项，需求方远程验收主口径之一） |
