# gateway-net 方案文档（PLAN v5——零代码改动方案轮；需求方确认后实施）

> v5 更新：①提交前缀改 docs(gateway-net) ②PLAN.md 迁方案 docs/ 子目录 ③代码目录结构与规范章追加 ④services 每服务一目录自包含 ⑤文档再优化
> 既有维持：TS 手动指引/单挂载禁双/删除清单/TS 状态持久化/ET toml 单源/检测按服务拆分/Makefile 零逻辑/每服务独立 supervisord

## 1) 代码目录结构（目标树全景）

```
solutions/gateway-net/
├── Makefile                          ← 总 Makefile（调各服务 Makefile+总 check 汇总）
├── compose/
│   └── docker-compose.yml            ← 双服务 host 形态（net+app）
├── docs/
│   └── PLAN.md                       ← 本文档
├── services/                         ← 每服务一目录（自包含）
│   ├── tailscale/
│   │   ├── tailscale-setup.py        ← join+域名+cert 拉取
│   │   ├── ts-check.sh               ← TS 门连通检测
│   │   ├── Makefile                  ← et-check/ts-check 等本服务目标
│   │   └── supervisord-tailscale.conf
│   ├── easytier/
│   │   ├── easytier-check.sh         ← ET 门连通检测
│   │   ├── Makefile                  ← et-check 等本服务目标
│   │   └── supervisord-easytier.conf
│   ├── cloudflared/
│   │   ├── cloudflared-setup.py      ← tunnel 创建+ingress
│   │   ├── cf-check.sh               ← CF 门连通检测
│   │   ├── Makefile                  ← cf-check 本服务目标
│   │   └── supervisord-cloudflared.conf
│   ├── discover/
│   │   ├── net-discover.py           ← 发现器（events→名录→渲染→热加载）
│   │   ├── Makefile                  ← discover-check 本服务目标
│   │   └── supervisord-discover.conf
│   ├── caddy/
│   │   ├── Caddyfile（种子——net-discover 渲染覆写）
│   │   ├── discover.caddy（种子）
│   │   ├── homepage/index.html（状态表渲染产物）
│   │   └── supervisord-caddy.conf
│   └── gateway-serve.sh              ← 总编排脚本（Stage1→探针→Stage2）
├── tests/                            ← bats 断言
├── README.md                         ← 使用文档
└── runtime/                          ← 全部挂载产物（gitignore）
    ├── certs/ certs-ts/ state/ shared-conf/ homepage/ logs/
```

## 2) 规范集

### 命名规范
- 脚本=功能命名（network-prep/gateway-serve/net-discover——零 stage 阶段前缀）
- conf=supervisord-<服务名>.conf（每服务一 conf——进程隔离）
- 检测=<服务名>-check.sh（per 服务独立检测）
- Makefile 目标=<服务名>-check / <服务名>-restart 等（前缀=服务名）

### 语言卫生（Makefile 零逻辑）
- Makefile 内禁止除 shell 外任何语言内联语法
- 需其他语言（python 等）→ 独立脚本文件（services/ 对应目录）
- Makefile 仅 shell 一行调用

### 挂载纪律
- runtime/ 顶层=全部挂载产物（certs/certs-ts/state/shared-conf/homepage/logs）
- **零卷**（本地 1:1 bind only）；**例外=tailscaled state 卷**（gateway-net-data）
- 双容器共享配置目录=shared-conf（net 写/app 读——零 localhost 硬编码）

### 凭据纪律
- gateway.yaml=凭据唯一事实源（直接值形态——gitignore 零入库）
- compose/.env=make env 渲染产物（gitignore；零手工编辑）
- 编排运行时 env 传导容器（零文件间接层）

### 模式切换规范
- Stage1 纯网络 ↔ Stage2 服务全量：compose service 粒度切换（up -d gateway-net / up -d gateway-app）
- 每服务可独立调试：`docker exec gateway-net supervisorctl -c <conf> restart <program>`

## 5) 文档再优化
- 本文档=PLAN v5（结构对齐后——目录树全景+规范集+per-service 自包含目录）
- README.md 随实施更新（八命令流+快速开始）
