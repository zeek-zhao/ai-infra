# gateway-net 实施计划（plan.md——实施阶段/步骤/验证）

> 本文档管实施阶段拆分与执行步骤。设计/架构见 docs/design.md；迁移见 docs/migration.md。

## 实施阶段

| 阶段 | 内容 | 前置 |
|---|---|---|
| P1 | compose 双服务 host 形态（gateway-net/gateway-app） | — |
| P2 | services 每服务一目录自包含（tailscale/easytier/cloudflared/discover——per 目录脚本+Makefile+conf） | P1 |
| P3 | Makefile compose 薄层（config/certs/env/up/down/logs/check/reload 八目标） | P2 |
| P4 | 每服务 Makefile 自包含（start/reload/stop per 服务——supervisorctl -c 控制） | P2 |
| P5 | 测试下沉（tests 移各服务目录 test/ 或同目录） | P2 |
| P6 | 输出规范化+连通探针+零 localhost grep+bats 回归 | P3-P5 |

## 验证矩阵
- make up（compose 双服务 up）→ 三门 curl（LAN/TS/ET 200）
- make check（全检测汇总）→ 容器+三门+证书+名录
- make down → 双容器停+状态清
- docker exec gateway-net supervisorctl -c <conf> restart <program> → 单服务重启隔离
