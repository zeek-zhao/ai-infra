# gateway-net 设计文档（design.md——网络平面架构/目录树全景/规范集/文件列表/输入输出/凭据来源）

> v7（2026-12-31，需求方五项文档更新轮）：
> ①runtime/ 裁撤——论证+结论：产物全入单卷，本地零 runtime/（§4.3）
> ②.env.example 删除——配置单源模板=gateway-net.sample.yaml（§4.4）
> ③每服务 IO 按网络模式区分（host/shared 分述）+EasyTier IP/名字 toml 匹配链（§1.2/§6）
> ④卷设计单卷化：全服务共用 gateway-net-data（沿用 round-31 设计命名），重启刷新各自输出（§4.3）
> ⑤凭据来源章（逐服务获取方式）（§7）
> v8（2026-12-31，scripts/ 独立脚本目录轮）：⑥顶层收敛三文件（Makefile/sample/README）——脚本统一入 scripts/ 分类目录（config/orchestrate/prep/check）+总检规范化命名 gateway-net-check.sh（§3/§5）
> 既有维持：范围收敛三网络服务（caddy/discover 归 gateway-app）/仅 toml bind ro/凭据 .env 渲染传导/Makefile 零逻辑/每服务独立 supervisord/test 下沉/检测按服务拆分/TS 状态持久化

## 1 网络平面架构

### 1.1 Tailscale 平面（TS 门）
- join：tailscaled 常驻 + tailscale up 按 authkey 入网；authkey 经 .env 渲染传导（TS_AUTHKEY），零硬编码零入库。
- state：tailscaled 状态入 **gateway-net-data 卷子路径**（持久化——容器重建零重登录、设备身份不漂移）。
- MagicDNS：节点按 hostname 注册 MagicDNS 名称（`<hostname>.<tailnet>.ts.net`）——TS 门地址=MagicDNS 名；容器内 resolv 零覆写（up 参数 accept-dns=false——实施实测口径）；按名流程（下线→查→删→建）沿用 gateway 侧手动指引（ts-magicdns-guide.md 随服务下沉）。
- 官方证书拉取：tailscale cert 按 MagicDNS 名拉官方证书（ts.crt/ts.key）→ 卷内 certs-ts 子路径；前置=tailnet HTTPS 开启（管理面一次性动作，见手动指引）。证书供 caddy（gateway-app 域）直接消费，零自签混用。

### 1.2 EasyTier 平面（ET 门）
- toml 单源：组网参数（网络名/密钥/对端/tun IP/设备名）全部在宿主 toml 唯一事实源；容器内零配置改写。
- **toml 匹配链（IP/名字动态生成）**：gateway-net.yaml config_file → EASYTIER_CONFIG_FILE（.env）→ compose bind ro 挂载 → toml dev_name=设备名、ipv4=tun IP（dhcp=false）→ setup 校验 + certgen SAN 按 toml 值生成 → check 按 toml 值匹配确认 tun 设备与 IP → 就绪判据。部署实态（2026-12-31 需求方 toml）：dev_name=easytier、ipv4=10.126.126.3/24；规格拍板参考=tun0/10.126.126.10——文档与脚本零写死，实际值一律以部署 toml 为准。
- 挂载：toml 以 bind ro 进容器（本方案唯一 bind）——路径由 EASYTIER_CONFIG_FILE 变量驱动：yaml config_file 改路径，compose 挂载跟随。
- 组网面：easytier-core 常驻；局域网发现与虚拟网路由由 toml 定义。

### 1.3 cloudflared 平面（CF 门）
- tunnel：cloudflared-setup 按 hostname 幂等创建 tunnel + ingress 规则 + DNS CNAME；cloudflared tunnel run 常驻。
- 凭据：CF_EMAIL / CF_API_KEY 经 .env 传导；tunnel 凭据 JSON → 卷内子路径（持久复用）。

### 1.4 连通探针
- per 服务探针：ts-check.sh / easytier-check.sh / cf-check.sh 三脚本各管一门，互不掺和。
- 总 check：顶层 Makefile check 汇总三探针+容器态+证书态，报告 → 卷内 logs 子路径。
- ET 就绪判据（多条件齐才算就绪）：tun 设备在位（按 toml dev_name 匹配）+ tun IP 确绑（按 toml ipv4 匹配，当前=10.126.126.10/24）+ 局域网发现（发现数>0）+ ping 至少一个通。
- 三门 200 端到端验收（LAN/TS/ET 经 caddy）依赖 app 侧在场，归 gateway-app 域联调项——net 侧探针止于网络层连通。

## 2 范围边界（gateway-net vs gateway-app）

| 域 | 成员 | 职责 |
|---|---|---|
| gateway-net（本方案） | tailscale / easytier / cloudflared | 纯网络准备与维持：三门打通+三门探针 |
| gateway-app（另一域，本方案零涉及） | caddy / discover | 服务面：反代、容器发现、homepage |

- 边界判据：net 侧产出（MagicDNS 名、官方证书、tun 网可达、tunnel 域名）= app 侧消费输入；net 侧不消费 app 侧任何产物。
- 双域交接唯一点：gateway-net-data 卷内 shared-conf 子路径（net 写 / app 域读——app 侧挂载方式归 gateway-app 域方案）。
- 跨域全链编排脚本（gateway-serve.sh 一类）不归本方案；gateway-net 自身编排=顶层 Makefile+scripts/orchestrate。

## 3 目录树全景（per 服务自包含）

```
solutions/gateway-net/
├── Makefile                            ← 总 Makefile 薄层（config/certs/env/up/reload/down/logs/check 八目标；check=三探针加总汇总）
├── gateway-net.sample.yaml             ← 配置单源模板（唯一模板；复制为 gateway-net.yaml 填写后渲染；实件 gitignore）
├── scripts/                            ← v8 独立脚本目录（四类分类，顶层零散置脚本）
│   ├── config/
│   │   └── env-render.py               ← 配置渲染类：gateway-net.yaml → compose/.env（.env=gitignore 渲染产物）
│   ├── orchestrate/
│   │   ├── cert-gen.sh                 ← 部署编排类：证书制备（certgen 包装；SAN 按 toml 匹配值）
│   │   ├── net-up.sh                   ← 部署编排类：up 序列（.env 校验→compose up→prep→report）
│   │   └── net-reload.sh               ← 部署编排类：reload 序列（env 重渲染→compose 强制重建）
│   ├── prep/
│   │   ├── network-prep.py             ← 网络准备类：三门按序准备+逐门状态表（任意门异常跳过不阻断）
│   │   └── network-report.py           ← 网络准备类：状态表 JSON 终端渲染
│   └── check/
│       └── gateway-net-check.sh        ← 检测汇总类：总检（原顶层 check.sh 规范化改名 <域>-check.sh）
├── compose/
│   ├── docker-compose.yml              ← 网络服务编排（shared 默认形态；单卷 gateway-net-data+唯一 toml bind）
│   └── compose.host.yml                ← host override 叠加层（模式切换用）
├── docs/
│   ├── design.md                       ← 本文档（架构/目录/规范/文件列表/输入输出/凭据来源）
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
│   │   ├── easytier-setup.py           ← toml 校验+certgen SAN 对齐（按 toml 匹配值）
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
└── README.md                           ← 使用文档（实施期随结构落地）
```

- **零 runtime/**：运行态产物不落仓库目录——全部入 gateway-net-data 卷（论证与结论见 §4.3）。
- **零 .env.example**：配置单源模板=gateway-net.sample.yaml（见 §4.4）。
- **scripts/ 独立目录（v8）**：脚本零散落顶层——分类入 scripts/{config,orchestrate,prep,check}/；顶层文件仅 Makefile/gateway-net.sample.yaml/README.md。

## 4 规范集

### 4.1 命名规范
- 脚本=功能命名（network-prep / env-render / *-check）——零阶段临时词，命名一次到位不再改。
- scripts/ 分类路径（v8）=scripts/<分类>/<功能名>.<ext>——分类=config（配置渲染）/orchestrate（部署编排）/prep（网络准备）/check（检测汇总）；总检=<域>-check.sh（gateway-net-check.sh），per 服务=<服务名>-check.sh。
- conf=supervisord-<服务名>.conf（每服务一 conf）；检测=<服务名>-check.sh；Makefile 目标=服务名前缀（ts-check / et-check / cf-check）。
- 配置=gateway-net.sample.yaml（sample 可入库；实件 gateway-net.yaml gitignore）。

### 4.2 Makefile 零逻辑
- Makefile 仅做目标编排：每目标一行 shell 调用（调用 scripts/ 下脚本），禁内联业务逻辑。
- 需 python 等语言→独立脚本文件（scripts/ 或 services/ 对应目录落位）；Makefile 与脚本分离。

### 4.3 挂载与卷设计（v7 单卷化——runtime/ 裁撤）
**runtime/ 裁撤论证**：容器 root 运行——产物若落宿主本地目录，=以 root 属主写宿主路径（权限污染+宿主路径耦合+多机部署路径漂移）；且运行态本不入库（原 runtime/ 仅以 gitignore 形态存在），仓库内保留该目录只增加宿主路径依赖。
**结论（需求方拍板）**：**移除本地 runtime/ 目录——产物全部入卷，本地零 runtime/**。
**卷设计**：全部服务共用单一命名卷 **gateway-net-data**（沿用 round-31 设计命名）：
- 承载：各服务输出+临时数据；tailscaled state 子路径（持久化）；certs-ts 证书子路径；tunnel 凭据子路径；状态表/日志/报告子路径；shared-conf 跨域交接子路径（net 写/app 读）。
- 分区：卷内按服务前缀子目录（tailscale/ easytier/ cloudflared/ state/ certs-ts/ shared-conf/ logs/ reports/——精确子路径实施轮在 compose 落定）。
- **输出刷新纪律**：服务重启（supervisorctl restart / 容器重启）时由各自 setup 幂等重跑，刷新卷内本服务输出子目录——证书/状态表/报告恒最新，零陈旧产物消费。
- 唯一 bind：EasyTier toml——`${EASYTIER_CONFIG_FILE}:/etc/easytier/config.toml:ro`（不变）；除此之外零 bind。
- 单挂载禁双：同一产物零 bind+卷双路径挂载。

### 4.4 配置单源模板（v7——.env.example 删除）
- 链路：gateway-net.sample.yaml（唯一模板，可入库，凭据空串占位）→ `make config` 复制为 gateway-net.yaml（gitignore）→ 需求方填写 → env-render.py 渲染 compose/.env（gitignore 渲染产物）→ compose environment 注入 → 容器内脚本按名读取。
- .env.example 删除理由：变量清单与来源注释已全量在 sample yaml 逐项注释中——双模板=双事实源漂移；单源模板形态下 .env 纯渲染产物，零手工编辑。
- 全链零真实凭据入库；sample 只允许空串占位；编排运行时 env 传导（零文件间接层）。

### 4.5 模式切换（shared 默认，host override）
- 默认 shared：compose 默认桥接网（服务按名互通；NET_ADMIN 与 /dev/net/tun 按需声明）。
- host override：compose.host.yml 叠加 network_mode: host（宿主 tun/宿主网络直通场景）。
- 切换命令：`docker compose -f compose/docker-compose.yml -f compose/compose.host.yml up -d`（零文件改写）。
- 单服务调试：`docker exec gateway-net supervisorctl -c <对应 conf> restart <program>`。

## 5 文件命名与文件列表（需求方审核用——逐文件表）

### 5.1 顶层文件（v8 收敛三文件）
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| Makefile | 总编排薄层：config/certs/env/up/reload/down/logs/check 八目标；每目标一行调用 scripts/ 下脚本；check=三探针+总检加总 | 人工 `make <目标>` | scripts/ 各脚本 / compose 引擎 |
| gateway-net.sample.yaml | 配置单源模板（唯一模板；逐项注释；直接值空串占位） | `make config` 副本为 gateway-net.yaml（需求方填写） | scripts/config/env-render.py |
| README.md | 使用文档（八命令流+快速开始） | 人工 | 人工 |

### 5.2 scripts/（v8 独立脚本目录——四类分类）
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| config/env-render.py | 配置渲染类：gateway-net.yaml → compose/.env（凭据零入库；.env=渲染产物零手工编辑） | Makefile env 目标 | compose（environment 注入） |
| orchestrate/cert-gen.sh | 部署编排类：证书制备（certgen 包装；SAN 按 toml 匹配值）→ 卷内 certs 子路径 | Makefile certs 目标 | caddy（app 域经卷消费） |
| orchestrate/net-up.sh | 部署编排类：up 序列（.env 校验→compose up→容器内 prep→report 渲染） | Makefile up 目标 | 全链部署流程 |
| orchestrate/net-reload.sh | 部署编排类：reload 序列（env 重渲染→compose 强制重建） | Makefile reload 目标 | 凭据/配置热生效 |
| prep/network-prep.py | 网络准备类：三门按序准备+状态表（逐门 try/except 不阻断，恒 exit 0）；状态表 → 卷内 reports 子路径 | net-up.sh（容器内执行） | network-report / caddy（app 域读门地址） |
| prep/network-report.py | 网络准备类：状态表 JSON 终端渲染（逐门成功/跳过+原因+下一步） | net-up.sh 尾步（容器内执行） | 终端 |
| check/gateway-net-check.sh | 检测汇总类：总检（容器态/三探针/证书 汇总报告 → 卷内 logs 子路径） | Makefile check 目标 | 终端 + 卷内 check-report |

### 5.3 compose/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| docker-compose.yml | 三网络服务编排（shared 默认；单卷 gateway-net-data+唯一 toml bind ro） | Makefile up/down/logs/check | docker compose 引擎 |
| compose.host.yml | host override 叠加层（network_mode: host） | `make up` host 形态 / 手工 -f 叠加 | docker compose 引擎 |

### 5.4 services/tailscale/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| tailscale-setup.py | TS 按名流程：join→域名→官方证书拉取；重启幂等刷新输出 | supervisord-tailscale.conf（自启+守护） | MagicDNS 域名 / ts.crt+ts.key → 卷内 certs-ts 子路径 |
| ts-check.sh | TS 门连通探针（域名解析/证书在位/状态在位） | 本目录 Makefile check；scripts/check/gateway-net-check.sh | 终端+汇总 |
| Makefile | 本服务 start/reload/stop/restart/check（一行调用） | 人工 / 顶层 Makefile | supervisorctl -c supervisord-tailscale.conf |
| supervisord-tailscale.conf | tailscaled + tailscale-setup 双 program | compose entrypoint | 容器内进程管理（单服务重启隔离） |
| ts-magicdns-guide.md | TS 手动操作指引（按名流程细节） | 人工查阅 | 人工 |
| test/ts-check.bats | ts-check 断言（下沉测试） | bats | CI/人工验收 |

### 5.5 services/easytier/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| easytier-setup.py | toml 核验（dev_name/ipv4/dhcp 提取——toml 驱动零写死；core 常驻归 supervisord） | supervisord-easytier.conf（自启一次性） | easytier.json（卷内 reports）；cert-gen.sh SAN 依据 |
| easytier-check.sh | ET 门探针+就绪判据（按 toml 匹配 tun 设备/IP；局域网发现/ping≥1） | 本目录 Makefile check；scripts/check/gateway-net-check.sh | 终端+汇总 |
| Makefile | start/reload/stop/restart/check（et-check） | 人工 / 顶层 Makefile | supervisorctl -c supervisord-easytier.conf |
| supervisord-easytier.conf | easytier-core 单 program | compose entrypoint | 容器内进程管理（单服务重启隔离） |
| test/et-check.bats | et-check 断言 | bats | CI/人工验收 |

### 5.6 services/cloudflared/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| cloudflared-setup.py | tunnel 创建+ingress+DNS CNAME（幂等按名）；重启刷新凭据/状态 | supervisord-cloudflared.conf（自启） | tunnel 凭据 → 卷内子路径 / CF 边缘 |
| cf-check.sh | CF 门连通探针（tunnel 态/CNAME 在位） | 本目录 Makefile check；scripts/check/gateway-net-check.sh | 终端+汇总 |
| Makefile | start/reload/stop/restart/check（cf-check） | 人工 / 顶层 Makefile | supervisorctl -c supervisord-cloudflared.conf |
| supervisord-cloudflared.conf | cloudflared-setup（一次性）+ tunnel run（常驻） | compose entrypoint | 容器内进程管理（单服务重启隔离） |
| test/cf-check.bats | cf-check 断言 | bats | CI/人工验收 |

### 5.7 docs/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| design.md | 架构/目录/规范/文件列表/输入输出/凭据来源（本文档） | 人工/PR 审核 | 需求方+实施方 |
| plan.md | 实施阶段/判据/验证矩阵 | 人工/PR 审核 | 实施方 |
| migration.md | 拆出步骤/路径映射/验收清单 | 人工/PR 审核 | 实施方 |

## 6 每服务输入输出说明（v7——按网络模式区分）

### 6.0 模式口径
- **host 模式**：network_mode: host——服务直接用宿主网络栈（接口/端口在宿主侧，宿主零 NAT 直达）。
- **shared 模式（默认）**：compose 桥接网——服务 netns 独立（接口/端口在容器侧；同网容器按名互达）。

### 6.1 tailscale
- 配置项：authkey / api_key / hostname（yaml components.tailscale → .env TS_AUTHKEY / TS_API_KEY / TS_HOSTNAME）；TS_STATE_DIR（卷子路径）。
- 输入（两模式同）：authkey/api_key（.env 传导）、state 子路径（既有身份复用）。
- **host 模式输出**：ts 接口在宿主网络栈（宿主直达 MagicDNS 网段）；MagicDNS 域名；ts.crt/ts.key → 卷内 certs-ts 子路径；状态表条目。
- **shared 模式输出**：ts 接口在容器 netns（同网容器按名互达）；MagicDNS 域名；证书/状态表落卷子路径；宿主与跨域消费经卷交接与网关路由（消费形态归 app 域方案）。

### 6.2 easytier
- 配置项：config_file（宿主 toml 路径 → EASYTIER_CONFIG_FILE）；tun IP/设备名=toml 匹配动态生成（匹配链见 §1.2；当前 toml 值=10.126.126.10/24、tun0）。
- 输入（两模式同）：toml（bind ro）、/dev/net/tun + NET_ADMIN。
- **host 模式输出**：tun 接口在宿主网络栈（宿主直达虚拟网）；局域网发现表；状态表条目。
- **shared 模式输出**：tun 接口在容器 netns（容器内服务经虚拟网互通）；发现表/状态表落卷子路径；跨域消费经卷交接。

### 6.3 cloudflared
- 配置项：email / api_key / hostname（yaml components.cloudflared → .env CF_EMAIL / CF_API_KEY / CF_HOSTNAME）。
- 输入（两模式同）：CF 凭据（.env 传导）、tunnel 凭据子路径（既有隧道复用）。
- **host 模式输出**：tunnel 进程经宿主栈直连 CF 边缘；ingress 目标可直达宿主端口；tunnel ID/公网域名。
- **shared 模式输出**：tunnel 进程在容器 netns 出网（桥接网 NAT 出站）；ingress 目标=同网服务名/容器内端口；tunnel 凭据/状态落卷子路径。

## 7 凭据来源章（v7——逐服务）

| 服务 | 凭据 | 获取方式 | 传导链 |
|---|---|---|---|
| tailscale | authkey | Tailscale 管理控制台→Settings→Keys 生成（reusable 推荐） | sample yaml components.tailscale.authkey → gateway-net.yaml 填写 → env-render → .env TS_AUTHKEY → 容器 env |
| tailscale | api_key | 同控制台→Settings→Keys（按名流程管理 API） | 同上 → .env TS_API_KEY |
| easytier | 无独立凭据 | 组网认证参数（网络名/网络密钥）在 toml 内——config_file 指向（toml 实件不入库） | 不经凭据链——toml bind ro 直挂 |
| cloudflared | Global API Key（与 email 成对） | dash.cloudflare.com→My Profile→API Tokens（Global API Key 双头认证） | sample yaml components.cloudflared.{email,api_key} → env-render → .env CF_EMAIL/CF_API_KEY |
| cloudflared | tunnel 凭据 | 非人工获取——cloudflared-setup 首建 tunnel 自动生成 | 卷内子路径持久化（复用零重建） |

- 通用纪律：真值只填 gateway-net.yaml（gitignore）；sample 零真值；.env 为渲染产物 gitignore；全链零入库零回显。
