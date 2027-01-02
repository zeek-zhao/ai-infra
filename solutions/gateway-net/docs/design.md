# gateway-net 设计文档（design.md——网络平面架构/目录树全景/规范集/文件列表/输入输出/凭据来源）

## 1 网络平面架构

### 1.1 Tailscale 平面（TS 门）
- join：tailscaled 常驻 + tailscale up 按 authkey 入网；authkey 经 .env 渲染传导（TS_AUTHKEY），零硬编码零入库。
- state：tailscaled 状态入 **gateway-net-data 卷子路径**（持久化——容器重建零重登录、设备身份不漂移）。
- MagicDNS：节点按 hostname 注册 MagicDNS 名称（`<hostname>.<tailnet>.ts.net`）——TS 门地址=MagicDNS 名；容器内 resolv 零覆写（up 参数 accept-dns=false——实施实测口径）；按名流程（下线→查→删→建）沿用 gateway 侧手动指引（ts-magicdns-guide.md 随服务下沉）。
- 官方证书拉取：tailscale cert 按 MagicDNS 名拉官方证书（ts.crt/ts.key）→ 卷内 certs-ts 子路径；前置=tailnet HTTPS 开启（管理面一次性动作，见手动指引）。证书供 caddy（gateway-app 域）直接消费，零自签混用。

### 1.2 EasyTier 平面（ET 门）
- toml 单源：组网参数（网络名/密钥/对端/tun IP/设备名）全部在各自 toml 唯一事实源；容器内零配置改写。
- **双源直配配置链（IP/名字=配置即所得）**：gateway-net.yaml shared_config_file/host_config_file → env-render → .env EASYTIER_CONFIG_FILE（per 实例）→ compose bind ro 挂载 → 运行 tun 实绑（dev_name=设备名、ipv4=tun IP，dhcp=false）→ check 按 toml 值匹配确认。部署实态：A=easytier-a@10.126.126.11、B=easytier-b@10.126.126.12（引导件由需求方自行维护——文档与脚本零写死，实际值一律以部署 toml 为准）。
- 挂载：toml 以 bind ro 进容器（本方案唯一 bind）——路径由 EASYTIER_CONFIG_FILE 变量驱动（双源直配路径）。
- 组网面：easytier-core 常驻；局域网发现与虚拟网路由由 toml 定义。

### 1.3 连通探针与 LAN 门
- per 服务探针：ts-check.sh / easytier-check.sh 两脚本各管一门，互不掺和。
- LAN 门：报告页自服务可达性（http://127.0.0.1:<REPORT_PORT>/ =200——net 平面唯一监听即报告页，LAN 可达性即报告页可达性）。
- 总 check：顶层 Makefile check 汇总两探针+LAN 门+容器态+证书态，报告 → 卷内 logs 子路径。
- ET 就绪判据（多条件齐才算就绪）：tun 设备在位（按 toml dev_name 匹配）+ tun IP 确绑（按 toml ipv4 匹配）+ 局域网发现（发现数>0）+ ping 至少一个通。
- 端到端 200 验收（LAN/TS/ET 经 caddy）依赖 app 侧在场，归 gateway-app 域联调项——net 侧探针止于网络层连通。

## 2 范围边界（gateway-net vs gateway-app）

| 域 | 成员 | 职责 |
|---|---|---|
| gateway-net（本方案） | tailscale / easytier | 纯网络准备与维持：两门打通+两门探针+LAN 报告页 |
| gateway-app（另一域，本方案零涉及） | caddy / discover | 服务面：反代、容器发现、homepage |

- 边界判据：net 侧产出（MagicDNS 名、官方证书、tun 网可达）= app 侧消费输入；net 侧不消费 app 侧任何产物。
- 双域交接唯一点：gateway-net-data 卷内 shared-conf 子路径（net 写 / app 域读——app 侧挂载方式归 gateway-app 域方案）。
- 跨域全链编排脚本（gateway-serve.sh 一类）不归本方案；gateway-net 自身编排=顶层 Makefile+scripts/orchestrate。

## 3 目录树全景（per 服务自包含）

```
solutions/gateway-net/
├── Makefile                            ← 总 Makefile 薄层（config/env/env-host/certs/certs-host/up/up-host/reload/reload-host/down/down-host/logs/logs-host/check/check-host；check=两探针+LAN+总检加总）
├── gateway-net.sample.yaml             ← 配置单源模板（唯一模板；复制为 gateway-net.yaml 填写后渲染；实件 gitignore）
├── scripts/                            ← 独立脚本目录（四类分类，顶层零散置脚本）
│   ├── config/
│   │   └── env-render.py               ← 配置渲染类：gateway-net.yaml → compose/.env(+.env.host 双实例)
│   ├── orchestrate/
│   │   ├── cert-gen.sh                 ← 部署编排类：证书制备（SAN 按 toml 匹配值）
│   │   ├── net-up.sh                   ← 部署编排类：up 序列（双实例参数化）
│   │   └── net-reload.sh               ← 部署编排类：reload 序列（双实例参数化）
│   ├── prep/
│   │   ├── network-prep.py             ← 网络准备类：两门按序核备+状态表
│   │   ├── network-report.py           ← 网络准备类：状态表 JSON 终端渲染
│   │   └── report-refresh.py           ← 网络准备类：60s 元数据+HTML 报告页合成循环
│   └── check/
│       └── gateway-net-check.sh        ← 检测汇总类：总检（原顶层 check.sh 规范化改名）
├── compose/
│   ├── docker-compose.yml              ← 网络服务编排（shared 默认形态；单卷 gateway-net-data+唯一 toml bind）
│   └── compose.host.yml                ← host 实例（B）形态合一叠加层（network_mode+容器名/卷名 distinct）
├── docs/
│   ├── design.md                       ← 本文档（架构/目录/规范/文件列表/输入输出/凭据来源）
│   ├── plan.md                         ← 实施阶段/判据/验证矩阵
│   ├── dual-mode-test-plan.md          ← 双模式并发测试方案（已实施）
│   └── report-compose-plan.md          ← 报告合成方案（元数据/HTML/:80/60s——已实施）
├── services/
│   ├── tailscale/
│   │   ├── tailscale-setup.py          ← join+MagicDNS 域名+官方证书拉取（按名流程）
│   │   ├── ts-check.sh                 ← TS 门连通探针
│   │   ├── Makefile                    ← start/reload/stop/restart/check（ts-check）
│   │   ├── supervisord-tailscale.conf  ← tailscaled + tailscale-setup + report 程序
│   │   ├── ts-magicdns-guide.md        ← TS 手动指引（随服务下沉）
│   │   └── test/ts-check.bats          ← 测试下沉
│   └── easytier/
│       ├── easytier-setup.py           ← toml 校验（按 toml 匹配值）
│       ├── easytier-check.sh           ← ET 门连通探针（就绪判据）
│       ├── Makefile                    ← start/reload/stop/restart/check（et-check）
│       ├── supervisord-easytier.conf   ← easytier-core + easytier-setup 程序
│       └── test/et-check.bats
└── README.md                           ← 使用文档（实施期随结构落地）
```

- **零 runtime/**：运行态产物不落仓库目录——全部入 gateway-net-data 卷（论证与结论见 §4.3）。
- **零 .env.example**：配置单源模板=gateway-net.sample.yaml（见 §4.4）。
- **scripts/ 独立目录（v8）**：脚本零散落顶层——分类入 scripts/{config,orchestrate,prep,check}/；顶层文件仅 Makefile/gateway-net.sample.yaml/README.md。

## 4 规范集

### 4.1 命名规范
- 脚本=功能命名（network-prep / env-render / *-check）——零阶段临时词，命名一次到位不再改。
- scripts/ 分类路径（v8）=scripts/<分类>/<功能名>.<ext>——分类=config（配置渲染）/orchestrate（部署编排）/prep（网络准备）/check（检测汇总）；总检=<域>-check.sh（gateway-net-check.sh），per 服务=<服务名>-check.sh。
- conf=supervisord-<服务名>.conf（每服务一 conf）；检测=<服务名>-check.sh；Makefile 目标=服务名前缀（ts-check / et-check）。
- 配置=gateway-net.sample.yaml（sample 可入库；实件 gateway-net.yaml gitignore）。

### 4.2 Makefile 零逻辑
- Makefile 仅做目标编排：每目标一行 shell 调用（调用 scripts/ 下脚本），禁内联业务逻辑。
- 需 python 等语言→独立脚本文件（对应目录落位）；Makefile 与脚本分离。

### 4.3 挂载与卷设计（单卷化——runtime/ 裁撤）
**runtime/ 裁撤论证**：容器 root 运行——产物若落宿主本地目录，=以 root 属主写宿主路径（权限污染+宿主路径耦合+多机部署路径漂移）；且运行态本不入库（原 runtime/ 仅以 gitignore 形态存在），仓库内保留该目录只增加宿主路径依赖。
**结论（需求方拍板）**：**移除本地 runtime/ 目录——产物全部入卷，本地零 runtime/**。
**卷设计**：全部服务共用单一命名卷 **gateway-net-data**（沿用 round-31 设计命名）：
- 承载：各服务输出+临时数据；tailscaled state 子路径（持久化）；certs-ts 证书子路径；状态表/日志/报告子路径；shared-conf 跨域交接子路径（net 写/app 读）。
- 分区：卷内按服务前缀子目录（tailscale/ easytier/ certs-ts/ shared-conf/ logs/ reports/——精确子路径实施轮在 compose 落定）。
- **输出刷新纪律**：服务重启（supervisorctl restart / 容器重启）时由各自 setup 幂等重跑，刷新卷内本服务输出子目录——证书/状态表/报告恒最新，零陈旧产物消费。
- 唯一 bind：EasyTier toml——`${EASYTIER_CONFIG_FILE}:/etc/easytier/config.toml:ro`（不变）；除此之外零 bind。
- 单挂载禁双：同一产物零 bind+卷双路径挂载。

### 4.4 配置单源模板（.env.example 删除）
- 链路：gateway-net.sample.yaml（唯一模板，可入库，凭据空串占位）→ `make config` 复制为 gateway-net.yaml（gitignore）→ 需求方填写（**双源 toml 路径直配**）→ env-render.py 渲染 compose/.env（gitignore 渲染产物）→ compose environment 注入 → 容器内脚本按名读取。
- .env.example 删除理由：变量清单与来源注释已全量在 sample yaml 逐项注释中——双模板=双事实源漂移；单源模板形态下 .env 纯渲染产物，零手工编辑。
- 全链零真实凭据入库；sample 只允许空串占位；编排运行时 env 传导（零文件间接层）。

### 4.5 模式切换（shared 默认，host override）
- 默认 shared：compose 默认桥接网（服务按名互通；NET_ADMIN 与 /dev/net/tun 按需声明）。
- host override：compose.host.yml 叠加 network_mode: host + 容器名/卷名 distinct（宿主 tun/宿主网络直通场景）。
- 切换命令：`make up-host`（等价 `docker compose -f compose/docker-compose.yml -f compose/compose.host.yml up -d`——零文件改写）。
- 单服务调试：`docker exec <实例容器> supervisorctl -c <对应 conf> restart <program>`。

## 5 文件命名与文件列表（需求方审核用——逐文件表）

### 5.1 顶层文件
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| Makefile | 总编排薄层：config/env/env-host/certs/certs-host/up/up-host/reload/reload-host/down/down-host/logs/logs-host/check/check-host 目标族；每目标一行调用 scripts/ 下脚本；check=两探针+LAN+总检加总 | 人工 `make <目标>` | scripts/ 各脚本 / compose 引擎 |
| gateway-net.sample.yaml | 配置单源模板（唯一模板；逐项注释；直接值空串占位） | `make config` 副本为 gateway-net.yaml（需求方填写） | scripts/config/env-render.py |
| README.md | 使用文档（八命令流+快速开始） | 人工 | 人工 |

### 5.2 scripts/（独立脚本目录——四类分类）
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| config/env-render.py | 配置渲染类：gateway-net.yaml → compose/.env(+.env.host 双实例) 渲染（凭据零入库；.env=渲染产物零手工编辑） | Makefile env/env-host 目标 | compose（environment 注入） |
| orchestrate/cert-gen.sh | 部署编排类：证书制备（SAN 按 toml 匹配值）→ 卷内 certs 子路径——双实例参数化 | Makefile certs/certs-host 目标 | caddy（app 域经卷消费） |
| orchestrate/net-up.sh | 部署编排类：up 序列（.env 校验→compose up→容器内核备→证书制备→状态表）——双实例参数化 | Makefile up/up-host 目标 | 全链部署流程 |
| orchestrate/net-reload.sh | 部署编排类：reload 序列（env 重渲染→compose 强制重建）——双实例参数化 | Makefile reload/reload-host 目标 | 凭据/配置热生效 |
| prep/network-prep.py | 网络准备类：两门按序核备+状态表（逐门 try/except 不阻断，恒 exit 0）；状态表 → 卷内 reports 子路径 | net-up/net-reload（容器内执行） | network-report / caddy（app 域读门地址） |
| prep/network-report.py | 网络准备类：状态表 JSON 终端渲染 | net-up/net-reload 尾步（容器内执行） | 终端 |
| prep/report-refresh.py | 网络准备类：60s 循环——元数据 yaml+HTML 报告页合成（原子替换；访问条目 per 实例）；自包含零 import 依赖 | supervisord report-refresh 程序 | NET 页 / 需求方远程测试 |
| check/gateway-net-check.sh | 检测汇总类：总检（容器态/LAN 门/两探针/证书 汇总 → 卷内 logs 子路径）——NET_CT_NAME 可覆写 | Makefile check/check-host 目标 | 终端 + 卷内 check-report |

> 优化裁定记录（2027-01-02）：两门核备双实现**保留**——importlib 直载形态在 A 容器（shared/桥接）ro-bind 视图下文件可见性间歇不稳（isfile 翻转+ENOENT：实测两败一成；B 容器 host 形态稳定）——如实裁定不消重；net-common.sh 抽取、LAN 探针 curl -fs、cert-gen 单表达式已落地；大脚本拆分 defer（下次功能改动顺势）。

### 5.3 compose/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| docker-compose.yml | 网络服务编排（shared 默认；单卷 gateway-net-data+唯一 toml bind ro） | Makefile up/down/logs/check | docker compose 引擎 |
| compose.host.yml | host 实例（B）形态合一叠加层（network_mode: host+容器名/卷名 distinct） | `make up-host/reload-host/down-host/logs-host/check-host` 目标 | docker compose 引擎 |

### 5.4 services/tailscale/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| tailscale-setup.py | TS 按名流程：join→域名→官方证书拉取；重启幂等刷新输出 | supervisord-tailscale.conf（自启+守护） | MagicDNS 域名 / ts.crt+ts.key→卷内 certs-ts 子路径 |
| ts-check.sh | TS 门连通探针（状态/IPv4/MagicDNS 精确名/官方证书） | 本目录 Makefile check；scripts/check/gateway-net-check.sh | 终端+汇总 |
| Makefile | 本服务 start/reload/stop/restart/check（一行调用） | 人工 / 顶层 Makefile | supervisorctl -c supervisord-tailscale.conf |
| supervisord-tailscale.conf | tailscaled + tailscale-setup + report 程序组 | compose entrypoint | 容器内进程管理（单服务重启隔离） |
| ts-magicdns-guide.md | TS 手动操作指引（按名流程细节） | 人工查阅 | 人工 |
| test/ts-check.bats | ts-check 断言（下沉测试） | bats | CI/人工验收 |

### 5.5 services/easytier/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| easytier-setup.py | toml 核验（dev_name/ipv4/dhcp 提取——toml 驱动零写死；core 常驻归 supervisord） | supervisord-easytier.conf（自启一次性） | easytier.json（卷内 reports） |
| easytier-check.sh | ET 门探针+就绪判据（按 toml 匹配 tun 设备/IP；局域网发现/ping≥1） | 本目录 Makefile check；scripts/check/gateway-net-check.sh | 终端+汇总 |
| Makefile | start/reload/stop/restart/check（et-check） | 人工 / 顶层 Makefile | supervisorctl -c supervisord-easytier.conf |
| supervisord-easytier.conf | easytier-core 常驻 + easytier-setup 一次性 | compose entrypoint | 容器内进程管理（单服务重启隔离） |
| test/et-check.bats | et-check 断言 | bats | CI/人工验收 |

### 5.6 docs/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| design.md | 架构/目录/规范/文件列表/输入输出/凭据来源（本文档） | 人工/PR 审核 | 需求方+实施方 |
| plan.md | 实施阶段/判据/验证矩阵 | 人工/PR 审核 | 实施方 |
| dual-mode-test-plan.md | 双模式并发测试方案（已实施——隔离矩阵/流程/冲突清单） | 人工/PR 审核 | 需求方+实施方 |
| report-compose-plan.md | 报告合成方案（元数据/HTML/:80/60s——已实施） | 人工/PR 审核 | 需求方+实施方 |

## 6 每服务输入输出说明（按网络模式区分）

### 6.0 模式口径
- **host 模式**：network_mode: host——服务直接用宿主网络栈（接口/端口在宿主侧，宿主零 NAT 直达）。
- **shared 模式（默认）**：compose 桥接网——服务 netns 独立（接口/端口在容器侧；同网容器按名互达）。

### 6.1 tailscale
- 配置项：authkey / api_key / hostname（yaml components.tailscale → .env TS_AUTHKEY / TS_API_KEY / TS_HOSTNAME）；TS_STATE_DIR（卷子路径）。
- 输入（两模式同）：authkey/api_key（.env 传导）、state 子路径（既有身份复用）。
- **host 模式输出**：ts 接口在宿主网络栈（宿主直达 MagicDNS 网段）；MagicDNS 域名；ts.crt/ts.key → 卷内 certs-ts 子路径；状态表条目。
- **shared 模式输出**：ts 接口在容器 netns（同网容器按名互达）；MagicDNS 域名；证书/状态表落卷子路径；宿主与跨域消费经卷交接与网关路由（消费形态归 app 域方案）。

### 6.2 easytier
- 配置项：shared_config_file / host_config_file（yaml → .env EASYTIER_CONFIG_FILE per 实例）；tun IP/设备名=toml 匹配动态生成（匹配链见 §1.2；部署实态以部署 toml 为准）。
- 输入（两模式同）：toml（bind ro）、/dev/net/tun + NET_ADMIN。
- **host 模式输出**：tun 接口在宿主网络栈（宿主直达虚拟网）；局域网发现表；状态表条目。
- **shared 模式输出**：tun 接口在容器 netns（容器内服务经虚拟网互通）；发现表/状态表落卷子路径；跨域消费经卷交接。

## 7 凭据来源（逐服务）

| 服务 | 凭据 | 获取方式 | 传导链 |
|---|---|---|---|
| tailscale | authkey | Tailscale 管理控制台→Settings→Keys 生成（reusable 推荐） | sample yaml components.tailscale.authkey → gateway-net.yaml 填写 → env-render → .env TS_AUTHKEY → 容器 env |
| tailscale | api_key | 同控制台→Settings→Keys（按名流程管理 API） | 同上 → .env TS_API_KEY |
| easytier | 无独立凭据 | 组网认证参数（网络名/网络密钥）在 toml 内——config_file 指向（toml 实件不入库） | 不经凭据链——toml bind ro 直挂 |

- 通用纪律：真值只填 gateway-net.yaml（gitignore）；sample 零真值；.env 为渲染产物 gitignore；全链零入库零回显。


## gateway-net 双模式并发测试方案（dual-mode——host+shared 两实例并发）

| 资源 | shared 实例（A） | host 实例（B） | 判定 |
|---|---|---|---|
| compose project | gateway-net | gateway-net-host（-p 指定） | distinct ✓ |
| 容器名 | gateway-net | gateway-net-host（override 指定） | distinct ✓ |
| 网络形态 | 桥接（容器自身 netns） | network_mode: host（宿主 netns） | netns 隔离 ✓ |
| compose 网络 | gateway-net_default | host 形态无桥接网 | ✓ |
| 数据卷 | gateway-net-data（字面名） | gateway-net-host-data（override 指定） | distinct ✓ |
| TS 节点名 | gateway（MagicDNS=gateway.tail0b7621.ts.net） | gateway-host（=gateway-host.tail0b7621.ts.net） | distinct ✓——同一 tailnet 多节点合法 |
| TS join IP | 100.x 新分配 | 100.x 新分配（必然互异） | 自动 distinct ✓ |
| TS state | 卷内 state/tailscale 子路径 | 同（各自卷） | ✓ |
| TS authkey | 同一 reusable key（多设备合用合法——authkey 非冲突资源） | 同 | ✓ |
| ET toml | 派生 et-a.toml（dev_name=easytier-a / ipv4=10.126.126.11） | 派生 et-b.toml（dev_name=easytier-b / ipv4=10.126.126.12）——调试期默认，yaml 可覆盖 | distinct ✓（形态②自动派生） |
| tun 设备 | 容器自身 netns 内（easytier-a） | 宿主 netns（easytier-b） | netns 隔离+dev_name distinct ✓ |
| 服务端口 | 报告页 :80（netns 内独占） | 报告页 127.0.0.1:18080（loopback） | ✓ 零宿主端口映射 |
| supervisord socket/日志 | 各自容器文件系统 | 同 | ✓ 跨容器天然隔离 |
| /dev/net/tun+NET_ADMIN | 挂载声明 | 挂载声明 | 设备文件共享、tun 创建 per-netns ✓ |

