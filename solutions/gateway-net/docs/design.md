# gateway-net 设计文档（design.md——网络平面架构/目录树全景/规范集/文件列表/输入输出）

> v6（2026-12-31，5372e89 回退后方案重整轮）。历轮结论全量并入，本轮要点：
> ①范围收敛：gateway-net 仅含 tailscale / easytier / cloudflared 三网络服务；caddy 与 discover 归 gateway-app 域（边界见 §2）
> ②挂载纪律反转：仅 EasyTier toml bind ro，其余一律卷
> ③模式切换：shared 默认，host override 叠加
> ④判据固化：ET 就绪=tun IP+局域网发现+ping≥1 通；EASYTIER_CONFIG_FILE 变量驱动挂载
> 既有维持：TS 手动指引 / 单挂载禁双 / 删除清单 / TS 状态持久化 / ET toml 单源 / 检测按服务拆分 / Makefile 零逻辑 / 每服务独立 supervisord / test 下沉

## 1 网络平面架构

### 1.1 Tailscale 平面（TS 门）
- join：tailscaled 常驻 + tailscale up 按 authkey 入网；authkey 经 .env 渲染传导（TS_AUTHKEY），零硬编码零入库。
- state：tailscaled 状态目录落持久卷（gateway-net-data）——容器重建零重登录、设备身份不漂移。
- MagicDNS：启用 accept-dns，节点按 hostname 注册 MagicDNS 名称（`<hostname>.<tailnet>.ts.net`）——TS 门地址=MagicDNS 名；按名流程（下线→查→删→建）沿用 gateway 侧手动指引（ts-magicdns-guide.md 随服务下沉）。
- 官方证书拉取：tailscale cert 按 MagicDNS 名拉官方证书（ts.crt/ts.key）→ certs-ts 卷；前置=tailnet HTTPS 开启（管理面一次性动作，见手动指引）。证书供 caddy（gateway-app 域）直接消费，零自签混用。

### 1.2 EasyTier 平面（ET 门）
- toml 单源：组网参数（网络名/密钥/对端/虚拟网 IP）全部在宿主 toml 唯一事实源；容器内零配置改写。
- tun：gateway-net 节点虚拟网 IP 固定 **10.126.126.10/24**（需求方拍板口径；toml dhcp=false + ipv4 直写）。
- 挂载：toml 以 bind ro 进容器（本方案唯一 bind）——路径由 EASYTIER_CONFIG_FILE 变量驱动：yaml config_file 改路径，compose 挂载跟随。
- 组网面：easytier-core 常驻；局域网发现与虚拟网路由由 toml 定义。

### 1.3 cloudflared 平面（CF 门）
- tunnel：cloudflared-setup 按 hostname 幂等创建 tunnel + ingress 规则 + DNS CNAME；cloudflared tunnel run 常驻。
- 凭据：CF_EMAIL / CF_API_KEY 经 .env 传导；隧道凭据 JSON 落卷。

### 1.4 连通探针
- per 服务探针：ts-check.sh / easytier-check.sh / cf-check.sh 三脚本各管一门，互不掺和。
- 总 check：顶层 Makefile check 汇总三探针+容器态+证书态，报告落 runtime/logs/check-report.txt。
- ET 就绪判据（三条件齐才算就绪）：tun IP 出现（10.126.126.10 确绑）+ 局域网发现（对端/同网段可见）+ ping 至少一个通。
- 三门 200 端到端验收（LAN/TS/ET 经 caddy）依赖 app 侧在场，归 gateway-app 域联调项——net 侧探针止于网络层连通。

## 2 范围边界（gateway-net vs gateway-app）

| 域 | 成员 | 职责 |
|---|---|---|
| gateway-net（本方案） | tailscale / easytier / cloudflared | 纯网络准备与维持：三门打通+三门探针 |
| gateway-app（另一域，本方案零涉及） | caddy / discover | 服务面：反代、容器发现、homepage |

- 边界判据：net 侧产出（MagicDNS 名、官方证书、tun 网可达、tunnel 域名）= app 侧消费输入；net 侧不消费 app 侧任何产物。
- 双域交接唯一点=shared-conf 卷（net 写 / app 读）；除此之外两域零共享。
- 跨域全链编排脚本（gateway-serve.sh 一类）不归本方案；gateway-net 自身编排=顶层 Makefile+network-prep。

## 3 目录树全景（per 服务自包含）

```
solutions/gateway-net/
├── Makefile                            ← 总 Makefile 薄层（config/certs/env/up/reload/down/logs/check 八目标；check=三探针加总汇总）
├── gateway-net.sample.yaml             ← 配置唯一事实源样例（逐项注释；实件 gateway-net.yaml gitignore）
├── env-render.py                       ← 凭据渲染：yaml → compose/.env（凭据零入库）
├── network-prep.py                     ← 三网络门按序准备+逐门状态表（任意门异常跳过不阻断）
├── network-report.py                   ← 状态表 JSON 终端渲染
├── check.sh                            ← 总检：容器态/三探针/证书 汇总报告
├── compose/
│   ├── docker-compose.yml              ← 网络服务编排（shared 默认形态）
│   ├── compose.host.yml                ← host override 叠加层（模式切换用）
│   └── .env.example                    ← 变量名清单（实件 .env gitignore）
├── docs/
│   ├── design.md                       ← 本文档（架构/目录/规范/文件列表/输入输出）
│   ├── plan.md                         ← 实施阶段/判据/验证矩阵
│   └── migration.md                    ← 从 gateway 拆出/路径映射/验收清单
├── services/
│   ├── tailscale/
│   │   ├── tailscale-setup.py          ← join+MagicDNS 域名+官方证书拉取（按名流程）
│   │   ├── ts-check.sh                 ← TS 门连通探针
│   │   ├── Makefile                    ← start/reload/stop/restart/check（ts-check）
│   │   ├── supervisord-tailscale.conf  ← tailscaled + tailscale-setup 双 program
│   │   ├── ts-magicdns-guide.md        ← TS 手动指引（随服务下沉）
│   │   └── test/ts-check.bats          ← 测试下沉
│   ├── easytier/
│   │   ├── easytier-setup.py           ← toml 校验+certgen SAN 对齐（gate_ip）
│   │   ├── easytier-check.sh           ← ET 门连通探针（就绪判据）
│   │   ├── Makefile                    ← start/reload/stop/restart/check（et-check）
│   │   ├── supervisord-easytier.conf   ← easytier-core 单 program
│   │   └── test/et-check.bats
│   └── cloudflared/
│       ├── cloudflared-setup.py        ← tunnel 创建+ingress+DNS CNAME
│       ├── cf-check.sh                 ← CF 门连通探针
│       ├── Makefile                    ← start/reload/stop/restart/check（cf-check）
│       ├── supervisord-cloudflared.conf← cloudflared tunnel run 单 program
│       └── test/cf-check.bats
├── runtime/                            ← 全部挂载产物（gitignore）
│   └── certs/ certs-ts/ logs/ reports/
└── README.md                           ← 使用文档（实施期随 P1 落地）
```

注：caddy 与 discover 不在本树——归 gateway-app 域（§2 边界）。

## 4 规范集

### 4.1 命名规范
- 脚本=功能命名（network-prep / env-render / *-check）——零阶段临时词，命名一次到位不再改。
- conf=supervisord-<服务名>.conf（每服务一 conf）；检测=<服务名>-check.sh；Makefile 目标=服务名前缀（ts-check / et-check / cf-check）。
- 配置=gateway-net.sample.yaml（sample 可入库；实件 gateway-net.yaml gitignore）。

### 4.2 Makefile 零逻辑
- Makefile 仅做目标编排：每目标一行 shell 调用，禁内联业务逻辑。
- 需 python 等语言→独立脚本文件（对应目录落位）；Makefile 与脚本分离。

### 4.3 挂载纪律（v6 反转——仅 toml bind ro 其余卷）
- 唯一 bind：EasyTier toml——`${EASYTIER_CONFIG_FILE}:/etc/easytier/config.toml:ro`（变量驱动：yaml config_file 改路径→挂载跟随）。
- 其余一律卷：gateway-net-data（tailscaled state 持久）/ certs-ts（官方证书）/ shared-conf（net→app 交接卷）/ logs / reports / tunnel 凭据卷。
- 单挂载禁双：同一产物零 bind+卷双路径挂载。

### 4.4 凭据纪律（.env 渲染传导）
- 链路：gateway-net.yaml（事实源，gitignore 直接值）→ env-render.py → compose/.env（渲染产物，gitignore）→ compose environment 注入 → 容器内脚本按名读取。
- 全链零真实凭据入库；sample 只允许空串占位；编排运行时 env 传导（零文件间接层）。

### 4.5 模式切换（shared 默认，host override）
- 默认 shared：compose 默认桥接网（服务按名互通；NET_ADMIN 与 /dev/net/tun 按需声明）。
- host override：compose.host.yml 叠加 network_mode: host（宿主 tun/宿主网络直通场景）。
- 切换命令：`docker compose -f compose/docker-compose.yml -f compose/compose.host.yml up -d`（零文件改写）。
- 单服务调试：`docker exec gateway-net supervisorctl -c <对应 conf> restart <program>`。

## 5 文件命名与文件列表（需求方审核用——逐文件表）

### 5.1 顶层文件
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| Makefile | 总编排薄层：config/certs/env/up/reload/down/logs/check 八目标；check=三探针+总检加总 | 人工 `make <目标>` | compose 引擎 / check.sh / 各服务 Makefile |
| gateway-net.sample.yaml | 配置唯一事实源样例（逐项注释；直接值空串占位） | `make config` 副本为 gateway-net.yaml | env-render.py |
| env-render.py | yaml+gw-vars → compose/.env 渲染（凭据零入库） | Makefile env 目标 | compose（environment 注入） |
| network-prep.py | 三网络门按序准备+状态表 JSON（逐门 try/except 不阻断，恒 exit 0） | Makefile up 链 | network-report.py / caddy（app 域读门地址） |
| network-report.py | 状态表 JSON 终端渲染（逐门成功/跳过+原因+下一步） | Makefile up 尾步 | 终端 |
| check.sh | 总检：容器态/三探针/证书 汇总报告落 runtime/logs | Makefile check 目标 | 终端 + runtime/logs/check-report.txt |
| README.md | 使用文档（八命令流+快速开始） | 人工 | 人工 |

### 5.2 compose/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| docker-compose.yml | 三网络服务编排（shared 默认；卷清单；仅 toml bind ro） | Makefile up/down/logs/check | docker compose 引擎 |
| compose.host.yml | host override 叠加层（network_mode: host） | `make up` host 形态 / 手工 -f 叠加 | docker compose 引擎 |
| .env.example | 变量名清单（注释注明来源键） | `make env` 对照 | 人工（实件 .env gitignore） |

### 5.3 services/tailscale/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| tailscale-setup.py | TS 按名流程：join→域名→官方证书拉取 | supervisord-tailscale.conf（自启+守护） | MagicDNS 域名 / ts.crt+ts.key→certs-ts 卷 |
| ts-check.sh | TS 门连通探针（域名解析/证书在位/状态在位） | 本目录 Makefile check；顶层 check.sh | 终端+汇总 |
| Makefile | 本服务 start/reload/stop/restart/check（一行调用） | 人工 / 顶层 Makefile | supervisorctl -c supervisord-tailscale.conf |
| supervisord-tailscale.conf | tailscaled + tailscale-setup 双 program | compose entrypoint | 容器内进程管理（单服务重启隔离） |
| ts-magicdns-guide.md | TS 手动操作指引（按名流程细节） | 人工查阅 | 人工 |
| test/ts-check.bats | ts-check 断言（下沉测试） | bats | CI/人工验收 |

### 5.4 services/easytier/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| easytier-setup.py | toml 校验+certgen SAN 对齐（gate_ip=10.126.126.10） | Makefile up 链 / 容器内前置 | /etc/easytier/config.toml（bind ro 读） |
| easytier-check.sh | ET 门探针+就绪判据（tun IP/局域网发现/ping≥1） | 本目录 Makefile check；顶层 check.sh | 终端+汇总 |
| Makefile | start/reload/stop/restart/check（et-check） | 人工 / 顶层 Makefile | supervisorctl -c supervisord-easytier.conf |
| supervisord-easytier.conf | easytier-core 单 program | compose entrypoint | 容器内进程管理（单服务重启隔离） |
| test/et-check.bats | et-check 断言 | bats | CI/人工验收 |

### 5.5 services/cloudflared/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| cloudflared-setup.py | tunnel 创建+ingress+DNS CNAME（幂等按名） | supervisord-cloudflared.conf（自启） | tunnel 凭据→卷 / CF 边缘 |
| cf-check.sh | CF 门连通探针（tunnel 态/CNAME 在位） | 本目录 Makefile check；顶层 check.sh | 终端+汇总 |
| Makefile | start/reload/stop/restart/check（cf-check） | 人工 / 顶层 Makefile | supervisorctl -c supervisord-cloudflared.conf |
| supervisord-cloudflared.conf | cloudflared-setup（一次性）+ tunnel run（常驻） | compose entrypoint | 容器内进程管理（单服务重启隔离） |
| test/cf-check.bats | cf-check 断言 | bats | CI/人工验收 |

### 5.6 docs/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| design.md | 架构/目录/规范/文件列表/输入输出（本文档） | 人工/PR 审核 | 需求方+实施方 |
| plan.md | 实施阶段/判据/验证矩阵 | 人工/PR 审核 | 实施方 |
| migration.md | 拆出步骤/路径映射/验收清单 | 人工/PR 审核 | 实施方 |

## 6 每服务输入输出说明（配置项/输入/输出）

### 6.1 tailscale
- 配置项：authkey / api_key / hostname（yaml components.tailscale → .env TS_AUTHKEY / TS_API_KEY / TS_HOSTNAME）；TS_STATE_DIR（state 卷内路径）。
- 输入：TS_AUTHKEY（join）、TS_API_KEY（按名流程 API）、TS_HOSTNAME（MagicDNS 名）、state 卷（既有身份复用）。
- 输出：join 态 + MagicDNS 域名（`<hostname>.<tailnet>.ts.net`）+ 官方证书 ts.crt/ts.key（certs-ts 卷）+ 状态表条目（runtime/reports/network-status.json）。

### 6.2 easytier
- 配置项：config_file（toml 宿主路径——EASYTIER_CONFIG_FILE 挂载跟随）；gate_ip=10.126.126.10（certgen SAN+探针口径）。
- 输入：toml（bind ro：网络名/密钥/对端/tun ipv4）、/dev/net/tun + NET_ADMIN。
- 输出：tun 接口（10.126.126.10/24）+ 虚拟网路由/局域网发现 + 状态表条目。

### 6.3 cloudflared
- 配置项：email / api_key / hostname（yaml components.cloudflared → .env CF_EMAIL / CF_API_KEY / CF_HOSTNAME）。
- 输入：CF 凭据（.env 传导）、tunnel 凭据卷（既有隧道复用）。
- 输出：tunnel ID + 公网域名（CNAME 就绪）+ 隧道常驻进程 + 状态表条目。
