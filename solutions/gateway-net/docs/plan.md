# gateway-net 实施计划（plan.md——实施阶段/判据/验证）

> 本文档管实施阶段拆分、执行判据与验证。设计/架构见 design.md；迁移见 migration.md。
> v6（2026-12-31，5372e89 回退后基线）：范围收敛三网络服务；检测三目标加总 check；每服务独立 supervisord；判据与变量驱动挂载固化。

## 1 实施阶段

| 阶段 | 内容 | 前置 | 完成判据 |
|---|---|---|---|
| P1 结构落地 | solutions/gateway-net 骨架：顶层（Makefile / sample yaml / env-render / network-prep / network-report / check.sh）+ compose/ + docs/ + services/{tailscale,easytier,cloudflared}/（各含 Makefile+setup+check+supervisord conf+test/）+ runtime/ | — | 目录树与 design.md §3 逐项一致 |
| P2 compose 叠加 | docker-compose.yml（shared 默认）+ compose.host.yml（host override）+ .env.example；卷纪律=仅 EASYTIER_CONFIG_FILE toml bind ro，其余卷 | P1 | compose config 校验过；挂载清单复核=1 bind+N 卷 |
| P3 per 服务 Makefile | 三服务目录 Makefile（start/reload/stop/restart/check）+顶层 Makefile 八目标薄层 | P2 | 每目标一行调用（零逻辑复核过） |
| P4 检测按服务拆分 | ts-check / et-check / cf-check 各一目标（per 服务 Makefile）；顶层 check=三探针+总检加总汇总 | P3 | make check 单命令出全量汇总 |
| P5 每网络服务独立 supervisord | supervisord-{tailscale,easytier,cloudflared}.conf 三份不放一块；compose entrypoint 按 conf 起实例 | P2 | 单服务重启隔离实测：restart tailscale 零影响 ET/CF |
| P6 测试下沉+回归 | test/*.bats 下沉各服务目录；bats 回归 | P3–P5 | bats 全绿 |

## 2 关键实施纪律
- Makefile 零逻辑：目标=一行 shell 调用；python 逻辑独立脚本（design.md §4.2）。
- 每服务独立 supervisord：一服务一 conf 一实例；`supervisorctl -c <conf> restart <program>`；禁多服务共 conf（单服务重启隔离）。
- 检测目标命名：et-check / ts-check / cf-check 各一目标；check=加总汇总（报告落 runtime/logs/check-report.txt）。
- 挂载：唯一 bind=EASYTIER_CONFIG_FILE 指向 toml（ro）；其余全卷（design.md §4.3）。

## 3 ET 就绪判据（et-check 通过口径）
三条件齐=就绪，缺一即不就绪：
1. tun IP 出现：tun 接口 10.126.126.10/24 确绑。
2. 局域网发现：虚拟网对端/同网段地址可见（发现数>0）。
3. ping 至少一个通：对发现对端 ping，≥1 通。
对端离线=外部依赖不达标，判不就绪——不静默放行。

## 4 EASYTIER_CONFIG_FILE 变量驱动挂载
- compose 卷段写法：`- ${EASYTIER_CONFIG_FILE}:/etc/easytier/config.toml:ro`。
- 驱动链：gateway-net.yaml config_file → env-render → .env EASYTIER_CONFIG_FILE → compose 挂载跟随。
- 效果：yaml config_file 改路径，挂载自动跟随；容器内路径恒 /etc/easytier/config.toml（零容器内改动、零中转拷贝）。
- .env 缺该变量=up 前置校验拦截（零空挂载）。

## 5 验证矩阵
| 命令/动作 | 预期 |
|---|---|
| make config | sample 副本生成（手编后生效） |
| make env | compose/.env 渲染（凭据零入库复核） |
| make up | 三网络服务起+逐门状态表（N/3）+终态清单 |
| make check | ts/et/cf 三探针+总检全绿汇总 |
| make reload | 凭据/配置改后全链重建热生效 |
| make down | 容器停+状态清（runtime 保留） |
| make logs | 三服务日志跟随 |
| host override 演练 | -f 叠加起 host 形态后回落 shared 零残留 |
| 单服务重启隔离 | supervisorctl -c supervisord-easytier.conf restart easytier-core：tailscale/cloudflared 零扰动 |
| 三门 200 端到端（LAN/TS/ET 经 caddy） | gateway-app 域联调项——依赖 app 侧在场，非本方案单方验收口径 |
