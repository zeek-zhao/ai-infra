# gateway-app 实施计划（plan.md——实施阶段/种子时序链判据/验证矩阵）

> v1（2026-12-31，文档先行轮——本文档零实现代码）：阶段 P1–P6+模板化时序链专节+验证矩阵；形态基准=net 侧 v8。
> 设计/架构见 design.md；迁移映射见 migration.md。

## 1 实施阶段

| 阶段 | 内容 | 前置 | 完成判据 |
|---|---|---|---|
| P1 结构落地 | solutions/gateway-app 骨架：顶层三文件（Makefile / gateway-app.sample.yaml / README.md）+scripts/（config/render/orchestrate/check 四类）+compose/+docs/+services/{caddy,discover}/（各含 Makefile+conf+脚本+check+test/）+.gitignore（gateway-app.yaml/compose/.env）——**零顶层散置脚本、零 runtime/、零 .env.example** | 本方案（PR 审核过） | 目录树与 design.md §3 逐项一致 |
| P2 compose | docker-compose.yml（单容器 gateway-app：gateway-net-data :ro+gateway-app-data+唯一 docker.sock ro bind；shared 默认）+compose.host.yml（host override） | P1 | compose config 校验过；挂载清单复核=2 卷+1 bind |
| P3 per 服务 Makefile | services/{caddy,discover}/Makefile（start/reload/stop/restart/check）+顶层七目标薄层（一行调用 scripts/ 脚本） | P2 | 每目标一行调用（零逻辑复核过） |
| P4 检测按服务拆分 | caddy-check / discover-check 各一目标（per 服务 Makefile）；scripts/check/gateway-app-check.sh 总检=容器态+双探针+卷消费态加总 | P3 | make check 单命令出全量汇总 |
| P5 supervisord 拆分 | supervisord-{caddy,discover}.conf 双实例独立 socket；entrypoint-app.sh 序引导（discover 先起→就绪判据→caddy 后起）；compose entrypoint 挂接 | P2 | 单服务重启隔离实测：restart net-discover 零影响 caddy、restart caddy 零影响 discover |
| P6 测试下沉+回归 | test/{caddy,discover}-check.bats 下沉双服务目录；bats 回归 | P3–P5 | bats 全绿 |

## 2 关键实施纪律
- Makefile 零逻辑：目标=一行 shell 调用（调用 scripts/ 下脚本）；python 逻辑独立脚本（design.md §4.2）。
- scripts/ 分类纪律：脚本零散落顶层——config/render/orchestrate/check 四类落位（render=app 域渲染类，分类纪律同 net 侧）；总检=scripts/check/gateway-app-check.sh。
- per 服务独立 supervisord：一服务一 conf 一实例（独立 socket 文件）；`supervisorctl -c <conf> restart <program>`；禁多服务共 conf（单服务重启隔离）。
- 检测目标命名：caddy-check / discover-check 各一目标；check=加总汇总（报告 → 卷内 logs 子路径）。
- 挂载与卷：2 卷（gateway-net-data :ro 消费 / gateway-app-data 产物）+唯一 bind=/var/run/docker.sock:ro；宿主零 runtime/（root 产物入卷——design.md §4.3）。
- 配置单源模板：sample → make config 副本 → 需求方填写 → env-render 渲染 .env（零手工编辑零 .env.example）；.env 零凭据键。
- 解耦铁律：零 toml 解析、零 gate_ip 键、零 net 侧 yaml/.env 读取——EASYTIER_IP/network-status/certs 全部卷 :ro 消费（design.md §1.2）。
- 镜像制品：gateway-app 镜像归顶层 docker/ 集中目录+GitHub Actions（ci-only）——实施轮按镜像体系需求另立（本方案零 FROM 零 Dockerfile）。

## 3 模板化时序链（种子先行零报错）
一次性时序链，缺一环即拦截报错显式失败（零空配置启动、零缺文件循环刷屏）：
1. 宿主侧 `make env`：env-render 产出 .env（NET_MODE / LAN_PORT / SITE_DOMAIN / DISCOVER_NETWORKS / CADDY_SITES / HOST_LAN_IPS——零凭据键）。
2. `make up`：compose up gateway-app（depends_on gateway-net——net 在场=卷产出在前；net 不在场=前置校验拦截）。
3. 容器内 discover 实例先起：起始全量渲染 → 名录（容器条目+宿主条目）落卷。
4. caddy-render：Caddyfile.tmpl+caddy_sites+名录 → 种子 Caddyfile+站点片段落卷（caddy 子路径）。
5. 在位判据：名录文件非空+种子 Caddyfile 存在且 `caddy validate` 通过——判据不过=entrypoint-app.sh 拦截报错退出（零静默空载）。
6. caddy 实例后起：加载种子配置；运行期 discover 事件触发重渲染+caddy admin API 热加载（零重启）。
- 判据固化：第 5 步判据=discover-check 与 caddy-check 共用的就绪前置（脚本化；test/*.bats 覆盖）。
- 种子刷新纪律：make reload=重渲染种子后强制重建——渲染产物恒最新，零陈旧配置消费（同 net 侧输出刷新纪律）。

## 4 NET_MODE 变量驱动
- 驱动链：gateway-app.yaml NET_MODE → env-render → .env NET_MODE → app-up.sh 按值拼装 compose -f 序列（shared=基础文件；host=叠加 compose.host.yml）。
- 独立口径：NET_MODE 仅存在于 gateway-app.yaml——零读取 gateway-net 侧任何键（app/net 形态各自独立，双域可异形态共存）。
- .env 缺 NET_MODE=up 前置校验拦截（零空形态误判）。

## 5 验证矩阵
| 命令/动作 | 预期 |
|---|---|
| make config | sample 副本生成（单源模板——手编后生效） |
| make env | compose/.env 渲染（零凭据键复核；DISCOVER_NETWORKS/CADDY_SITES 序列化正确；HOST_LAN_IPS 宿主全集） |
| make up（gateway-net 不在场） | depends_on/前置校验拦截显式报错（零半启动） |
| make up | 容器起+种子时序链全过+双 supervisord 实例 status 双 RUNNING |
| make check | caddy-check+discover-check+总检全绿汇总（报告落卷） |
| make reload | 配置/条目改后全链重建热生效 |
| make logs | 双服务日志跟随 |
| make down | 容器停（卷产物保留——保留口径实施轮定） |
| MODE=host 演练 | host 形态起后回落 shared 零残留（零文件改写） |
| 单服务重启隔离 | restart net-discover：caddy 零扰动；restart caddy：discover 零扰动 |
| 种子先行（清卷冷起） | 卷清空后冷起：种子时序链零报错走通 |
| 新站点条目零改码 | caddy_sites 加条目→make reload→新路由生效（零代码改动） |
| 新容器自动发现 | 配置网络内新容器起→名录更新→按名反代生效（事件触发） |
| 宿主条目反代 | upstream=宿主条目→经宿主出网 IP 可达 |
| 卷只读复核 | app 容器对 gateway-net-data 零写（:ro 挂载+运行期零写回证据） |
| 三门 200 端到端 | LAN/TS/ET 经 caddy 三门 200——依赖 net 侧在场（双域联调项，非本方案单方验收口径） |
