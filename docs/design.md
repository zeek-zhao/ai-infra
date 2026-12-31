# gateway-net 方案文档（PLAN v5——零代码改动方案轮；需求方确认后实施）

> v5 更新：①提交前缀改 docs(gateway-net) ②design.md 迁方案 docs/ 子目录 ③代码目录结构与规范章追加 ④services 每服务一目录自包含 ⑤文档再优化
> 既有维持：TS 手动指引/单挂载禁双/删除清单/TS 状态持久化/ET toml 单源/检测按服务拆分/Makefile 零逻辑/每服务独立 supervisord

## 1) 代码目录结构（目标树全景）

```
solutions/gateway-net/
├── Makefile                          ← 总 Makefile（调各服务 Makefile+总 check 汇总）
├── compose/
│   └── docker-compose.yml            ← 双服务 host 形态（net+app）
├── docs/
│   └── design.md                       ← 本文档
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


## 文件命名与文件列表（需求方审核用——逐文件表）

### 顶层文件
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| Makefile | 总 Makefile（调各服务 Makefile+总 check 汇总） | 人工 `make <target>` | 各服务 Makefile |
| gateway.sample.yaml | 配置唯一事实源（v4.2 直接值形态） | 人工 `make config` cp | env-render.py（凭据渲染） |

### compose/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| docker-compose.yml | 双服务 host 形态编排（gateway-net+gateway-app） | Makefile up/down/check | docker compose 引擎 |

### services/tailscale/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| tailscale-setup.py | TS 三键按名流程（join/域名/cert 拉取） | supervisord-tailscale.conf（自启）| MagicDNS 域名/官方证书→caddy |
| ts-check.sh | TS 门连通检测（四项） | make ts-check | 终端+汇总 |
| supervisord-tailscale.conf | tailscaled+tailscale-setup 双 program | compose entrypoint | 容器内进程管理 |

### services/easytier/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| easytier-check.sh | ET 门连通检测（四项+就绪判据） | make et-check | 终端+汇总 |
| supervisord-easytier.conf | easytier-core 单 program | compose entrypoint | easytier-core（tun0/config.toml） |

### services/cloudflared/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| cloudflared-setup.py | tunnel 创建+ingress+DNS CNAME | supervisord-cloudflared.conf（自启） | CF 边缘证书 |
| cf-check.sh | CF 门连通检测 | make cf-check | 终端+汇总 |
| supervisord-cloudflared.conf | cloudflared tunnel run 单 program | compose entrypoint | cloudflared 隧道进程 |

### services/discover/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| net-discover.py | ai-infra-net 容器发现器（events→名录→渲染→热加载） | supervisord-discover.conf（自启） | caddy 反代段（discover.caddy） |
| supervisord-discover.conf | net-discover 单 program | compose entrypoint | net-discover 进程 |

### services/caddy/（渲染产物目录——net-discover 生成）
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| Caddyfile | caddy 主配置（三门站点+import discover） | caddy run（gateway-app） | 三门流量 |
| discover.caddy | 容器发现反代段（按名渲染） | Caddyfile import | ai-infra-net 容器路由 |
| homepage/index.html | 空 homepage 静态页 | caddy file_server | 浏览器 HTTP GET |

### services/gateway-serve.sh
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| gateway-serve.sh | 总编排（Stage1 网络准备→探针→Stage2 服务→终态清单） | Makefile up/reload | 全链部署流程 |

### tests/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| gateway.bats | compose 形态断言 | bats tests/gateway.bats | CI/人工验收 |



## 文件命名与文件列表（需求方审核用——逐文件表）

### 目标目录树全景
```
solutions/gateway-net/
├── Makefile
├── compose/docker-compose.yml
├── docs/
│   ├── design.md      ← 设计（架构/目录/规范）
│   ├── plan.md        ← 计划（实施阶段/步骤/验证）
│   └── migration.md   ← 迁移（从 gateway 拆出/路径映射/验收）
├── services/
│   ├── tailscale/
│   │   ├── tailscale-setup.py
│   │   ├── ts-check.sh
│   │   ├── test/
│   │   │   └── ts-check.bats
│   │   ├── Makefile
│   │   └── supervisord-tailscale.conf
│   ├── easytier/
│   │   ├── easytier-check.sh
│   │   ├── test/
│   │   │   └── et-check.bats
│   │   ├── Makefile
│   │   └── supervisord-easytier.conf
│   ├── cloudflared/
│   │   ├── cloudflared-setup.py
│   │   ├── cf-check.sh
│   │   ├── test/
│   │   │   └── cf-check.bats
│   │   ├── Makefile
│   │   └── supervisord-cloudflared.conf
│   └── discover/
│       ├── net-discover.py
│       ├── test/
│       │   └── discover.bats
│       ├── Makefile
│       └── supervisord-discover.conf
├── gateway-app/
│   ├── caddy/（Caddyfile+discover.caddy+homepage/index.html）
│   ├── supervisord-app.conf（caddy+net-discover 双 program）
│   └── Makefile
├── runtime/（gitignore）
└── README.md
```

### 逐文件表（per 服务）

#### services/tailscale/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| tailscale-setup.py | TS 三键按名流程 | supervisord-tailscale.conf 自启 | MagicDNS 域名+官方证书 |
| ts-check.sh | TS 门连通检测 | make ts-check | 终端+汇总 |
| Makefile | start/reload/stop per 服务 | 人工/supervisorctl | supervisorctl -c conf |
| supervisord-tailscale.conf | tailscaled+setup 双 program | compose command | 容器内进程管理 |

#### services/easytier/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| easytier-check.sh | ET 门连通检测 | make et-check | 终端+汇总 |
| Makefile | start/reload/stop per 服务 | 人工/supervisorctl | supervisorctl -c conf |
| supervisord-easytier.conf | easytier-core 单 program | compose command | easytier-core（tun0） |

#### services/cloudflared/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| cloudflared-setup.py | tunnel 创建+ingress+DNS | supervisord-cloudflared.conf 自启 | CF 边缘证书 |
| cf-check.sh | CF 门连通检测 | make cf-check | 终端+汇总 |
| Makefile | start/reload/stop per 服务 | 人工/supervisorctl | supervisorctl -c conf |
| supervisord-cloudflared.conf | cloudflared 单 program | compose command | cloudflared 隧道 |

#### services/discover/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| net-discover.py | 发现器（events→名录→渲染→热加载） | supervisord-discover.conf 自启 | caddy 反代段 |
| Makefile | discover-check | 人工 | 终端 |
| supervisord-discover.conf | net-discover 单 program | compose command | net-discover 进程 |

#### gateway-app/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| caddy/Caddyfile | caddy 主配置（三门+import discover） | caddy run | 三门流量 |
| caddy/discover.caddy | 发现器反代段（按名渲染） | Caddyfile import | ai-infra-net 容器路由 |
| homepage/index.html | 空 homepage 静态页 | caddy file_server | 浏览器 |
| supervisord-app.conf | caddy+net-discover 双 program | compose command | 容器内进程管理 |
| Makefile | caddy start/reload | 人工 | — |

### net 服务范围=仅三网络服务（边界判定）
tailscale/easytier/cloudflared 归 gateway-net；caddy/discover 归 gateway-app。
gateway-net=网络准备与维持（纯网络）；gateway-app=服务面（caddy 反代+发现器+homepage）。

### 服务操作标准化（per 服务 Makefile）
每服务目录 Makefile 统一操作入口：
```makefile
start:   @supervisord -c /opt/ai-infra/scripts/supervisord-tailscale.conf
reload:  @supervisorctl -c /opt/ai-infra/scripts/supervisord-tailscale.conf restart tailscale
stop:    @supervisorctl -c /opt/ai-infra/scripts/supervisord-tailscale.conf shutdown
restart: @supervisorctl -c /opt/ai-infra/scripts/supervisord-tailscale.conf restart all
check:   @bash ts-check.sh
```

### 每服务输入输出说明
#### tailscale
- 输入：gateway.yaml authkey/api_key/hostname（env 传导）；TS_STATE_DIR（state 持久化）
- 输出：tailscale.json（join 态/dns_name/tls）+官方证书 ts.crt/ts.key
#### easytier
- 输入：gateway.yaml config_file（宿主 toml 路径）+gate_ip
- 输出：easytier.json（tun IP/mode）+tun0 接口（虚拟网接入）
#### cloudflared
- 输入：gateway.yaml email/api_key/hostname（env 传导）
- 输出：cloudflared.json（tunnel ID/域名）+隧道进程
#### discover
- 输入：docker.sock（只读——ai-infra-net 容器启停事件）+gateway.yaml 端口/域名
- 输出：Caddyfile discover 反代段+registry.json 名录
