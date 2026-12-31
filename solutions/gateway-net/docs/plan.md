# gateway-net 实施计划（plan.md——实施阶段/判据/验证）

> 本文档管实施阶段拆分、执行判据与验证。设计/架构见 design.md；迁移见 migration.md。
> v8（2026-12-31，scripts/ 独立脚本目录轮）：顶层收敛三文件；脚本分类入 scripts/（config/orchestrate/prep/check）；总检规范化命名 gateway-net-check.sh。
> v7（2026-12-31，需求方五项更新轮）：单卷 gateway-net-data+零 runtime/；.env.example 删除单源模板；判据按 toml 匹配；重启刷新各自输出。
> 基线=v6（5372e89 回退后）：范围收敛三网络服务；检测三目标加总 check；每服务独立 supervisord。

## 1 实施阶段

| 阶段 | 内容 | 前置 | 完成判据 |
|---|---|---|---|
| P1 结构落地 | solutions/gateway-net 骨架：顶层三文件（Makefile / gateway-net.sample.yaml / README.md）+ scripts/（config/orchestrate/prep/check 四类）+ compose/ + docs/ + services/{tailscale,easytier,cloudflared}/（各含 Makefile+setup+check+supervisord conf+test/）——**零本地 runtime/、零 .env.example、零脚本散落顶层** | — | 目录树与 design.md §3 逐项一致 |
| P2 compose 叠加 | docker-compose.yml（shared 默认）+ compose.host.yml（host override）；卷纪律=单卷 gateway-net-data（各服务输出+临时数据+state 子路径）+唯一 EASYTIER_CONFIG_FILE toml bind ro | P1 | compose config 校验过；挂载清单复核=1 bind+1 卷 |
| P3 per 服务 Makefile | 三服务目录 Makefile（start/reload/stop/restart/check）+顶层 Makefile 八目标薄层（一行调用 scripts/ 脚本） | P2 | 每目标一行调用（零逻辑复核过） |
| P4 检测按服务拆分 | ts-check / et-check / cf-check 各一目标（per 服务 Makefile）；scripts/check/gateway-net-check.sh 总检=三探针+容器态+证书加总 | P3 | make check 单命令出全量汇总 |
| P5 每网络服务独立 supervisord | supervisord-{tailscale,easytier,cloudflared}.conf 三份不放一块（独立 socket）；entrypoint-net.sh 三实例引导；compose entrypoint 挂接 | P2 | 单服务重启隔离实测：restart tailscale 零影响 ET/CF |
| P6 测试下沉+回归 | test/*.bats 下沉各服务目录；bats 回归 | P3–P5 | bats 全绿 |

## 2 关键实施纪律
- Makefile 零逻辑：目标=一行 shell 调用（调用 scripts/ 下脚本）；python 逻辑独立脚本（design.md §4.2）。
- scripts/ 分类纪律（v8）：脚本零散落顶层——config/orchestrate/prep/check 四类落位；总检=scripts/check/gateway-net-check.sh。
- 每服务独立 supervisord：一服务一 conf 一实例（独立 socket 文件）；`supervisorctl -c <conf> restart <program>`；禁多服务共 conf（单服务重启隔离）。
- 检测目标命名：et-check / ts-check / cf-check 各一目标；check=加总汇总（报告 → 卷内 logs 子路径）。
- 挂载与卷：唯一 bind=EASYTIER_CONFIG_FILE 指向 toml（ro）；产物零本地目录——全入单卷 gateway-net-data；服务重启时各自 setup 幂等刷新卷内本服务输出子目录（design.md §4.3）。
- 配置单源模板：sample yaml → make config 副本 → 需求方填写 → env-render 渲染 .env（零手工编辑零 .env.example）。

## 3 ET 就绪判据（et-check 通过口径）
多条件齐=就绪，缺一即不就绪（IP/设备名一律按 toml 匹配，零写死——匹配链见 design.md §1.2；部署实态 2026-12-31 需求方 toml：dev_name=easytier、ipv4=10.126.126.3/24，实际值以部署 toml 为准）：
1. tun 设备在位：按 toml dev_name 匹配确认接口存在。
2. tun IP 确绑：按 toml ipv4 匹配确认地址绑定。
3. 局域网发现：虚拟网对端/同网段地址可见（发现数>0）。
4. ping 至少一个通：对发现对端 ping，≥1 通。
对端离线=外部依赖不达标，判不就绪——不静默放行。

## 4 EASYTIER_CONFIG_FILE 变量驱动挂载
- compose 卷段写法：`- ${EASYTIER_CONFIG_FILE}:/etc/easytier/config.toml:ro`。
- 驱动链：gateway-net.yaml config_file → env-render → .env EASYTIER_CONFIG_FILE → compose 挂载跟随。
- 匹配链延伸：toml dev_name/ipv4 → setup certgen SAN 与 check 匹配口径（IP/名字动态生成——toml 驱动）。
- 效果：yaml config_file 改路径，挂载自动跟随；容器内路径恒 /etc/easytier/config.toml（零容器内改动、零中转拷贝）。
- .env 缺该变量=up 前置校验拦截（零空挂载）。

## 5 验证矩阵
| 命令/动作 | 预期 |
|---|---|
| make config | sample 副本生成（单源模板——手编后生效） |
| make env | compose/.env 渲染（渲染产物零手工编辑；凭据零入库复核） |
| make up | 三网络服务起+逐门状态表（N/3）+终态清单（状态表落卷） |
| make check | ts/et/cf 三探针+总检全绿汇总 |
| make reload | 凭据/配置改后全链重建热生效 |
| make down | 容器停+状态清（卷内产物保留口径实施轮定） |
| make logs | 三服务日志跟随 |
| host override 演练 | -f 叠加起 host 形态后回落 shared 零残留 |
| 单服务重启隔离 | supervisorctl -c supervisord-easytier.conf restart easytier-core：tailscale/cloudflared 零扰动 |
| 隔离自测（NET_CT_NAME 注入改名容器） | gwnet-selftest 全链起——三实例状态+restart tailscale conf 后 easytier-core PID 不变+三探针容器内实测 | — | 隔离 PASS；占位凭据下非绿项=外部依赖如实呈现（P5 证据） |
| 重启输出刷新 | 单服务重启后卷内该服务输出子目录刷新（证书/状态表/报告恒最新） |
| 三门 200 端到端（LAN/TS/ET 经 caddy） | gateway-app 域联调项——依赖 app 侧在场，非本方案单方验收口径 |
