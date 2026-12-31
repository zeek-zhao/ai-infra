# gateway-app 设计文档（design.md——服务平面架构/消费契约/边界/目录树全景/规范集/文件列表/输入输出/凭据来源）

> v1（2026-12-31，gateway-app 域文档先行轮——零实现代码）：
> ①范围收敛两服务：caddy（三门 serving+按名反代）+discover（发现器）；homepage 挂起注记（§1.1/§2）
> ②消费契约：gateway-net 产出卷 gateway-net-data 只读挂载——certs-ts / network-status / EASYTIER_IP 三消费项（§1.2）
> ③NET_MODE 独立配置项解耦——不读其他服务任何配置（§1.2/§4.4）
> ④net-discover 需求细化：配置化网络列表（零硬编码）+宿主 LAN 全出网 IP 名录（含宿主条目）+caddy 全模板化（Caddyfile.tmpl+caddy_sites 条目自动渲染）（§1.3/§1.4）
> ⑤per 服务自包含目录+启动依赖顺序（discover 先起→caddy 后起）+挂载纪律（零 bind 或最小——root 产物入卷）（§3/§4.3/§4.6）
> ⑥凭据来源章+每服务输入输出章（§6/§7）
> 形态基准=net 侧最新口径（solutions/gateway-net/docs/ v8：顶层三文件+scripts/ 分类目录+per 服务自包含+单卷纪律）。

## 1 服务平面架构

### 1.1 定位与组成
- gateway-app=服务平面：统一入口网关本体。职责=caddy 三门 serving+按名反代+net-discover 发现器。
- 三门口径沿用 net 侧（LAN 门/TS 门/ET 门）：net 侧负责三门打通与网络层探针；「三门 200 经 caddy」端到端验收归本域（net design §1.4 移交项，本文档承接）。
- homepage 挂起注记：homepage 组件挂起——本方案不部署不渲染站点（sample 注释态保留名额；恢复另轮需求评审）。挂起期兜底=caddy 健康自述基线（沿用旧单体 baseline 形态——三门可达性可视）。
- 单容器形态：gateway-app 单容器内 per 服务双 supervisord 实例（独立 conf 独立 socket）——单服务异常不影响另一服务监管（§4.6）。

### 1.2 消费契约（gateway-net → gateway-app）
- 唯一消费通道=命名卷 **gateway-net-data** 只读挂载（:ro 单挂载）——app 对该卷零写回零中转。

| 消费项 | 卷内子路径（net v8 分区） | 内容 | app 用途 |
|---|---|---|---|
| certs-ts | certs-ts/ | ts.crt/ts.key（TS 官方证书） | TS 门 TLS 终结 |
| certs | certs/ | 门证书（certgen——SAN 按 toml 匹配值：LAN IP+ET IP） | LAN/ET 门 TLS 终结 |
| network-status | reports/ + shared-conf/ | 网络状态表（逐门就绪态） | 就绪判断/健康注记渲染 |
| EASYTIER_IP | shared-conf/ | ET 门 IP（net 侧 toml 唯一事实源派生后写入） | ET 门站点渲染/探针 |

- 精确文件名与子路径以 net 侧 v8 卷分区实施落定为准（交接子路径=shared-conf，net 写 app 读）；实施轮以「对端文件在场」为消费判据，缺失=不就绪报错（零猜测零默认值兜底）。
- 解耦铁律：app 零 toml 解析、零 gate_ip 键、零 net 侧 yaml/.env 读取——EASYTIER_IP 一律卷消费；NET_MODE 为 app 自有独立配置项（§4.4）。

### 1.3 net-discover 发现器（需求细化）
- 持续监控=配置化 Docker 网络列表（discover.networks——ai-infra-net/gateway-net 等，零硬编码）：起始全量扫描+docker events（只读 socket）事件触发增量；列表变更 make reload 生效。
- 名录=「容器名称→IP」映射（逐网络聚合）+宿主条目（name=host、ip=宿主 LAN 全出网 IP 集——零硬编码零单 IP 假设）：供 caddy 按名反代（容器名/宿主名=路由标识，IP=上游）。
- 产出：名录 JSON+反代段（BEGIN/END 标记勿手改）→ 卷内 app 子路径；运行期经 caddy admin API 热加载（零重启）。
- 职能收敛：单发现器纪律——旧单体 route-sync 标签发现职能并入（退役原文件）；旧单体 net-discover 内 ET toml 中转段剥离（归 net 域，本域零涉及）。

### 1.4 caddy 全模板化（渲染链）
- 模板源=Caddyfile.tmpl（{{VAR}} 形态：全局块/门端口/证书路径/站点域名）。
- 条目源=caddy_sites（gateway-app.yaml 列表条目，形态见 gateway-app.sample.yaml 注释：name/match/path/host/upstream/gate/tls）。
- 渲染链单点（scripts/render/）：Caddyfile.tmpl+caddy_sites+名录 → 种子 Caddyfile+站点片段 → 卷内 caddy 子路径。新 IP/域名=加条目（yaml 条目或名录动态条目）→ 自动渲染配套，零改码。
- 静态/动态双轨保留：静态轨=caddy_sites 渲染片段；动态轨=discover 反代段（勿手改标记区）。

## 2 范围边界（gateway-net vs gateway-app）

| 域 | 成员 | 职责 |
|---|---|---|
| gateway-net | tailscale / easytier / cloudflared | 纯网络准备与维持：三门打通+网络层探针；卷产出（证书/状态表/门 IP） |
| gateway-app（本方案） | caddy / discover | 服务面：三门 serving+按名反代+容器/宿主发现；homepage 挂起 |

- 边界判据：net 产出=app 消费输入（§1.2）；app 不读 net 配置（只读卷产物）；net 不消费 app 任何产物（net 侧既定口径维持）。
- 双域交接唯一点=gateway-net-data 卷（net 写 / app 只读）。
- 跨域全链编排不归本方案单方（三门 200 端到端=双域联调项）；app 自身编排=顶层 Makefile 八命令流。

## 3 目录树全景（per 服务自包含）

```
solutions/gateway-app/
├── Makefile                            ← 总薄层：config/env/up/check/reload/down/logs 七目标（证书目标裁撤——证书=net 产出卷消费）+MODE 形态选择
├── gateway-app.sample.yaml             ← 配置单源模板（唯一模板；逐项注释；直接值空串占位；实件 gitignore）
├── README.md                           ← 八命令流使用说明（快速开始/命令表/单服务运维）
├── scripts/                            ← 独立脚本目录（分类=config/render/orchestrate/check；render 为 app 域渲染类——分类纪律同 net 侧，零散落顶层）
│   ├── config/
│   │   └── env-render.py               ← 配置渲染类：gateway-app.yaml → compose/.env（NET_MODE/端口/域名/网络列表/站点条目序列化；零凭据键零 toml 解析）
│   ├── render/
│   │   ├── Caddyfile.tmpl              ← caddy 全模板源（{{VAR}} 形态）
│   │   └── caddy-render.py             ← 渲染链单点：tmpl+caddy_sites+名录 → 种子 Caddyfile+片段 → 卷
│   ├── orchestrate/
│   │   ├── app-up.sh                   ← up 序列：.env 校验→种子渲染→compose up（discover 先/caddy 后序引导）
│   │   └── app-reload.sh               ← reload 序列：重渲染→强制重建
│   └── check/
│       └── gateway-app-check.sh        ← 总检：容器态+双服务探针+卷消费态汇总 → 卷内 logs 子路径
├── compose/
│   ├── docker-compose.yml              ← 单容器 gateway-app 编排（shared 默认：gateway-net-data :ro+gateway-app-data+唯一 docker.sock ro bind）
│   └── compose.host.yml                ← host override 叠加层（NET_MODE=host 形态）
├── docs/
│   ├── design.md                       ← 本文档（架构/消费契约/边界/目录/规范/文件列表/输入输出/凭据来源）
│   ├── plan.md                         ← 实施阶段/种子时序链判据/验证矩阵
│   └── migration.md                    ← 从 gateway 拆出映射/验收清单
├── services/
│   ├── caddy/
│   │   ├── Makefile                    ← start/reload/stop/restart/check（一行调用）
│   │   ├── supervisord-caddy.conf      ← caddy 单 program（独立 socket）
│   │   ├── caddy-check.sh              ← 三门 serving/反代探针
│   │   └── test/caddy-check.bats       ← 测试下沉
│   └── discover/
│       ├── Makefile                    ← 同上五目标
│       ├── supervisord-discover.conf   ← net-discover 常驻单 program（独立 socket）
│       ├── net-discover.py             ← 发现器（配置化网络列表+宿主条目）
│       ├── discover-check.sh           ← 名录新鲜度/网络可见探针
│       └── test/discover-check.bats
└──（顶层零散置脚本；零 runtime/；零 .env.example；零 Dockerfile——镜像制品归 docker/ 集中目录与 CI，实施轮按镜像体系需求另立）
```

## 4 规范集

### 4.1 命名规范（同 net 侧）
- conf=supervisord-<服务名>.conf（每服务一 conf）；检测=<服务名>-check.sh；总检=gateway-app-check.sh；Makefile 目标=服务名前缀（caddy-check / discover-check）。
- 配置=gateway-app.sample.yaml（sample 可入库；实件 gateway-app.yaml gitignore）。
- 脚本=功能命名——零阶段临时词，命名一次到位不再改。

### 4.2 Makefile 零逻辑（同 net 侧）
- 每目标一行 shell 调用（调用 scripts/ 下脚本）；python 逻辑独立脚本文件；禁内联业务逻辑。

### 4.3 挂载与卷设计（零 bind 或最小）
- 消费卷：gateway-net-data **:ro 单挂载**（容器内 /mnt/net-data 设计命名——certs/certs-ts/shared-conf/reports 子路径只读消费）。
- 产物卷：gateway-app-data（容器内 /mnt/app-data 设计命名——caddy 渲染产物/discover 名录/双服务日志/总检报告；root 产物入卷）。
- 唯一 bind（最小集）=/var/run/docker.sock:ro（发现器只读必需）；除此之外零 bind。单挂载禁双（同一产物零 bind+卷双路径）。
- 宿主零 runtime/ 目录、零宿主本地产物路径——root 权限污染/宿主路径耦合/多机漂移三问题随产物入卷消除（论证同 net v7）；旧单体 chown sweep 职能随 bind 消失而裁撤。

### 4.4 配置单源模板+NET_MODE 独立
- 链路：gateway-app.sample.yaml（唯一模板）→ `make config` 副本 gateway-app.yaml（gitignore）→ 需求方填写 → env-render.py → compose/.env（渲染产物零手工编辑）→ compose env 注入容器。
- .env 键集（app 域，零凭据键）：IMAGE / LAN_PORT / NET_MODE / SITE_DOMAIN / DISCOVER_NETWORKS（网络列表序列化）/ CADDY_SITES（站点条目 JSON 序列化——非凭据配置经 env 传导容器内渲染链）/ HOST_LAN_IPS（宿主 LAN 全出网 IP 集——宿主侧采集）。
- NET_MODE∈{shared, host}（缺省 shared）：gateway-app 自有键——与 gateway-net 侧形态互不读取互不约束（双域各自独立选形态）。
- 零 .env.example（理由同 net v7：变量清单=sample 逐项注释，双模板=双事实源漂移）。

### 4.5 模式切换（shared 默认，host override）
- 默认 shared：桥接网 netns——LAN 门经 compose 端口映射（LAN_PORT→443）；同网容器按名互达上游。
- host override：compose.host.yml 叠加 network_mode: host——caddy 直绑宿主栈（443/LAN_PORT），三门地址=宿主 LAN IP / MagicDNS 域名 / EASYTIER_IP。
- 切换命令：`make MODE=host up`（零文件改写）；单服务调试=`docker exec gateway-app supervisorctl -c <对应 conf> restart <program>`。

### 4.6 启动依赖顺序（种子先行零报错）
- 容器级：gateway-app depends_on gateway-net（net 在场=卷产出在前）。
- 容器内序引导（entrypoint-app.sh）：discover 实例先起 → 起始全量渲染（名录+反代段）→ 渲染链种子产物在位判据（名录非空+种子 Caddyfile 在卷且可解析）→ caddy 实例后起（加载种子配置）。
- 种子先行零报错：任一前置缺失=拦截报错显式失败（零空配置启动、零缺文件循环刷屏）；运行期 discover 事件触发重渲染+caddy admin API 热加载（零重启）。

## 5 文件命名与文件列表（需求方审核用——逐文件表）

### 5.1 顶层文件
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| Makefile | 八命令流薄层：config/env/up/check/reload/down/logs 七目标+MODE 形态选择；每目标一行调用 | 人工 `make <目标>` | scripts/ 各脚本 / compose 引擎 |
| gateway-app.sample.yaml | 配置单源模板（键：image/https_host_port/NET_MODE/site_domain/discover/caddy_sites/homepage 挂起注记段） | `make config` 副本为 gateway-app.yaml（需求方填写） | scripts/config/env-render.py |
| README.md | 八命令流使用说明（快速开始/命令表/MODE/单服务运维） | 人工 | 人工 |

### 5.2 scripts/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| config/env-render.py | yaml → compose/.env（零凭据键零 toml 解析；HOST_LAN_IPS 宿主侧采集） | Makefile env 目标 | compose |
| render/Caddyfile.tmpl | caddy 全模板源（{{VAR}}） | caddy-render.py | 渲染链 |
| render/caddy-render.py | 种子 Caddyfile+片段渲染（tmpl+caddy_sites+名录单点） | app-up.sh / 容器内 discover 事件触发 | caddy |
| orchestrate/app-up.sh | up 序列（.env 校验→种子渲染→序引导 compose up） | Makefile up 目标 | 全链部署流程 |
| orchestrate/app-reload.sh | reload 序列（重渲染→强制重建） | Makefile reload 目标 | 配置/条目热生效 |
| check/gateway-app-check.sh | 总检（容器态/caddy-check/discover-check/卷消费态汇总 → 卷内 logs 子路径） | Makefile check 目标 | 终端+卷内报告 |

### 5.3 compose/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| docker-compose.yml | 单容器 gateway-app 编排（shared 默认；gateway-net-data :ro+gateway-app-data+唯一 docker.sock ro bind） | Makefile up/down/logs/check | docker compose 引擎 |
| compose.host.yml | host override 叠加层（network_mode: host） | `make MODE=host up` | docker compose 引擎 |

### 5.4 services/caddy/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| Makefile | 本服务 start/reload/stop/restart/check（一行调用） | 人工 / 顶层 Makefile | supervisorctl -c supervisord-caddy.conf |
| supervisord-caddy.conf | caddy 单 program（独立 socket） | compose entrypoint | 容器内进程管理（单服务重启隔离） |
| caddy-check.sh | 三门 serving 探针（LAN/TS/ET 站点可达+证书在位）+反代抽样 | 本目录 Makefile check；scripts/check/gateway-app-check.sh | 终端+汇总 |
| test/caddy-check.bats | caddy-check 断言（下沉测试） | bats | CI/人工验收 |

### 5.5 services/discover/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| Makefile | 同上五目标 | 人工 / 顶层 Makefile | supervisorctl -c supervisord-discover.conf |
| supervisord-discover.conf | net-discover 常驻单 program（独立 socket） | compose entrypoint | 容器内进程管理（单服务重启隔离） |
| net-discover.py | 发现器：配置化网络列表持续监控+宿主条目名录+反代段渲染+admin API 热加载 | supervisord-discover.conf | 名录/反代段 → 卷；caddy |
| discover-check.sh | 名录新鲜度/配置网络可见/docker.sock 可达探针 | 本目录 Makefile check；scripts/check/gateway-app-check.sh | 终端+汇总 |
| test/discover-check.bats | discover-check 断言 | bats | CI/人工验收 |

### 5.6 docs/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| design.md | 架构/消费契约/边界/目录/规范/文件列表/输入输出/凭据来源（本文档） | 人工/PR 审核 | 需求方+实施方 |
| plan.md | 实施阶段/种子时序链判据/验证矩阵 | 人工/PR 审核 | 实施方 |
| migration.md | 从 gateway 拆出映射/验收清单 | 人工/PR 审核 | 实施方 |

## 6 每服务输入输出说明（按 NET_MODE 分述）

### 6.0 模式口径
- **host 模式**：network_mode: host——服务直接用宿主网络栈（端口在宿主侧，宿主零 NAT 直达）。
- **shared 模式（默认）**：compose 桥接网——服务 netns 独立（同网容器按名互达；宿主经端口映射可达）。

### 6.1 discover
- 配置项：networks（yaml discover.networks → .env DISCOVER_NETWORKS）；host_entries（宿主条目开关，缺省 true）；DOCKER_SOCKET（容器内恒 /var/run/docker.sock:ro）。
- 输入（两模式同）：docker.sock 只读（events/inspect API——events 过滤按配置列表，零硬编码）；HOST_LAN_IPS（.env 传导——宿主侧 env-render 以 hostname -I 全集采集，两模式同源零探测分歧）；网络列表配置。
- 输出（两模式同）：名录 JSON+反代段 → 卷内 app 子路径；事件触发重渲染+caddy admin API 热加载（单容器同 netns——localhost:2019 两模式直达）。宿主条目 host 模式=宿主栈直测，shared 模式=env 传导同源等价。

### 6.2 caddy
- 配置项：LAN_PORT / NET_MODE / SITE_DOMAIN / caddy_sites（渲染链消费）；证书路径=渲染 VAR（卷消费路径，零 yaml 键）。
- 输入（两模式同）：种子 Caddyfile+片段（渲染链产物）；certs/certs-ts 卷证书；名录（上游按名解析）；EASYTIER_IP（ET 门站点 VAR，卷消费）。
- **host 模式输出**：443+LAN_PORT 直绑宿主栈——LAN 门=宿主 LAN IP（443/LAN_PORT）；TS 门=MagicDNS 域名站点（certs-ts 官方证书）；ET 门=EASYTIER_IP 站点（certs 门证书）；按名反代（名录路由：容器名/宿主名 → IP 上游）。
- **shared 模式输出**：容器 netns 内 443——LAN 门经 compose 端口映射（LAN_PORT→443）宿主外可达；TS/ET 门=同 443 SNI/Host 路由+宿主端口映射承载（映射清单实施轮 compose 落定）；上游=同网容器按名解析（名录）；宿主条目上游经 HOST_LAN_IPS 可达。

## 7 凭据来源章

| 消费项 | 来源 | app 侧获取方式 |
|---|---|---|
| certs（门证书） | net 侧 cert-gen（certgen SAN 按 toml 匹配值） | 卷 gateway-net-data :ro 只读消费——零生成零续期动作 |
| certs-ts（TS 官方证书） | net 侧 tailscale cert（MagicDNS 名） | 同上 |
| network-status / EASYTIER_IP | net 侧 prep/report/shared-conf 写入 | 同上——对端文件缺失=不就绪报错（零默认值兜底） |
| gateway-app 自有凭据 | 无 | 本方案零凭据键——sample 空串占位纪律备用：未来新增凭据键一律直接值空串占位+实件 gitignore+env 传导零回显（同 net §7 通用纪律） |

- 通用纪律：真值只落 gateway-app.yaml（gitignore）；sample 零真值；.env 为渲染产物 gitignore；全链零入库零回显。
