# gateway-app 设计文档（design.md——服务平面架构/消费契约/边界/目录树全景/规范集/文件列表/输入输出/凭据来源）

> v1（2026-12-31，gateway-app 域文档先行轮——零实现代码）：范围收敛两服务（caddy+discover）+homepage 挂起注记；消费契约单卷只读三消费项；NET_MODE 独立配置项；net-discover 需求细化（配置化网络列表+宿主条目名录+caddy 全模板化）；per 服务自包含+启动依赖顺序+挂载纪律；凭据来源章+每服务输入输出章。
> v2（2027-01-01，双实例实态对齐轮——仍零实现代码）：
> ①消费契约升级：gateway-net 已双实例并发运行（A=shared / B=host——实态见 §1.2.1），gateway-app 支持消费双实例状态——形态选型三方案+推荐②待需求方拍板（§1.2.3）
> ②卷内子路径/键对接实态：certs / certs-ts / network-status（reports/network-status.json 逐键）/ EASYTIER_IP（双源——零独立文件零 toml 解析）/ certs-ts 条件产物纪律（§1.2.2）
> ③证书 SAN 实态对接：TS 两域名（gateway / gateway-host 各自 MagicDNS）/ LAN IP / ET IP toml 驱动（§1.2.2）
> ④NET_MODE 收编为 **net_discover.net_mode**（net-discover 独立配置项——shared=消费实例 A / host=消费实例 B）（§4.4）
> ⑤B 链目标族（若拍板②）：env-host/up-host/reload-host/down-host/logs-host/check-host——对齐 net 侧双链模式（§5.1/plan.md）
> 形态基准=net 侧最新口径（v8 三文档+dual-mode-test-plan+双实例已实施实态：顶层三文件+scripts/ 分类目录+per 服务自包含+双卷纪律+compose 叠加层三件套）。

## 1 服务平面架构

### 1.1 定位与组成
- gateway-app=服务平面：统一入口网关本体。职责=caddy 三门 serving+按名反代+net-discover 发现器。
- 三门口径沿用 net 侧（LAN 门/TS 门/ET 门）：net 侧负责三门打通与网络层探针；「三门 200 经 caddy」端到端验收归本域（net design §1.4 移交项，本文档承接）。
- homepage 挂起注记：homepage 组件挂起——本方案不部署不渲染站点（sample 注释态保留名额；恢复另轮需求评审）。挂起期兜底=caddy 健康自述基线（沿用旧单体 baseline 形态——三门可达性可视）。
- 单容器形态（每实例）：gateway-app 单容器内 per 服务双 supervisord 实例（独立 conf 独立 socket）——单服务异常不影响另一服务监管（§4.6）。

### 1.2 消费契约（gateway-net → gateway-app）

#### 1.2.1 gateway-net 实态（2027-01-01 双实例并发运行——消费前提）
| 实例 | 形态 | compose 项目 | 容器 | 数据卷 | TS 节点（MagicDNS） | ET（toml 派生） |
|---|---|---|---|---|---|---|
| A（主实例） | shared（桥接网 gateway-net_default） | gateway-net | gateway-net | gateway-net-data | gateway（gateway.<tailnet>.ts.net） | easytier-a@10.126.126.11 |
| B（并发实例） | host（宿主网络栈） | gateway-net-host | gateway-net-host | gateway-net-host-data | gateway-host（gateway-host.<tailnet>.ts.net） | easytier-b@10.126.126.12 |

- 双实例互为 distinct（compose 项目/容器/卷/TS 节点/ET IP 全隔离——net 侧 dual-mode-test-plan §1 矩阵实态）；两卷同构：/data 下 certs/ certs-ts/ cloudflared/ logs/ reports/ shared-conf/ state/ 七子路径。
- B 实例经 compose.host-override.yml（容器/卷名 distinct）+compose.host.yml（network_mode: host）叠加层起——net 侧既定双链模式（Makefile `*-host` 后缀目标族+双 .env 渲染）。

#### 1.2.2 消费项对接实态（卷内子路径/键——逐项）
| 消费项 | 卷内路径（两实例同构，各自卷） | 内容与键 | app 用途 |
|---|---|---|---|
| certs（门证书） | certs/gateway-net.crt + certs/gateway-net.key | CN=gateway-net.lan；SAN=**DNS:gateway-net.lan + IP:<LAN 首址——实态 10.22.67.214> + IP:<ET toml ipv4——A=10.126.126.11 / B=10.126.126.12>**（cert-gen.sh 按 toml 驱动生成；825 天） | LAN/ET 门 TLS 终结——SAN 实态全对齐 |
| certs-ts（TS 官方证书） | certs-ts/ts.crt + certs-ts/ts.key | CN/域名=各实例 MagicDNS 名（A=gateway.* / B=gateway-host.*——TS 两域名各自成对） | TS 门官方证书站点（零自签混用） |
| network-status（网络状态表） | reports/network-status.json | 逐门状态数组，每行键={gate, status, url, reason, hint}：Tailscale 行 url=MagicDNS 名；EasyTier 行 url=tun 绑定 IP；cloudflared 行 url=public 域名 | 就绪判断（status==成功）/门地址渲染（url 键）/健康注记 |
| EASYTIER_IP（ET 门 IP） | 零独立文件——**双源**：①network-status.json EasyTier 行 url ②certs 证书 SAN IP 项 | ET IP 由 net 侧 toml 派生链驱动（et-toml-derive→et-a(b).toml→bind ro→tun 绑定→SAN/状态表） | ET 门站点渲染/探针——app 零 toml 解析零 gate_ip 键 |
| 门状态旁证 | reports/tailscale.json（ok/dns_name/ip4）· easytier.json · cloudflared.json（ok/mode/public） | 各 setup 产物 JSON | 就绪判据细分（可选消费） |
| check-report（net 总检） | logs/check-report.txt | net 侧总检汇总追加日志 | app check 交叉引用（可选） |
| shared-conf（预留交接） | shared-conf/ | **当前实态零写入物——不作消费依据**（net v8 预留交接子路径；启用另轮契约） | — |

- **条件产物纪律**：certs-ts 为条件产物（官方证书未拉取时目录为空——A 实例实态即空）——消费判据=「在场才消费」：在位→渲染 TS 门官方证书站点；缺失→TS 门站点不渲染（降级 certs 门证书或跳过），check 如实报「未在位」，零猜测零默认值兜底。
- 解耦铁律维持：app 零 toml 解析、零 gate_ip 键、零 net 侧 yaml/.env 读取——门 IP/域名一律经卷内状态表与证书消费。

#### 1.2.3 双实例消费形态选型（三方案——推荐②，待需求方拍板）
| 方案 | 形态 | 覆盖 | 成本 | 评估 |
|---|---|---|---|---|
| ① 单实例跟随主实例 | gateway-app 单实例，net_discover.net_mode=shared，只读挂载 gateway-net-data 消费 A | 仅 A 栈服务面（B 栈=gateway-host 域名与 .12 无 serving 端点） | 最小（零新增资产） | 联调矩阵半覆盖——B 栈止于网络层 |
| ② 双实例镜像（推荐） | gateway-app（shared 消费 A 卷）+ gateway-app-host（host 形态消费 B 卷）——对称复刻 net 双实例 | 双栈各有服务面：TS 两域名/两 ET IP 均有 TLS 端点，三门 200 联调全覆盖 | 资源翻倍+双实例运维；实现模式=复刻 net 侧已验证双链（*-host 目标族+override 叠加层+双 .env 渲染） | 与 net 实态形态对称——验收矩阵完整 |
| ③ 单实例配置选择 | 单实例+net_discover.net_mode 选 shared\|host（切换=reload 重挂对应卷） | 运行期仅覆盖选中实例（切换可覆盖双栈但非「同时」） | 小 | 同期单选——不满足双栈并发验收 |
- **推荐②**：net 侧已拍板双实例并发并保持运行供验收；app 若单实例则 B 栈服务面缺失、联调矩阵半覆盖。②实现成本可控（net 侧 B 链模式已实操验证，直接复刻）；差异仅在 B 实例挂载 gateway-net-host-data:ro。
- 拍板前口径：本文档按②展开目录树/文件列表（§3/§5），①/③为②的真子集（裁去 B 链即得）——拍板裁剪零返工。

#### 1.2.4 消费纪律
- 唯一消费通道=对应实例数据卷只读挂载（:ro 单挂载）——app 对卷零写回零中转；精确文件名与子路径以 §1.2.2 实态为准，实施轮以「对端文件在场」为判据。
- NET_MODE（net_discover.net_mode）为 app 自有独立配置项——与 gateway-net 侧 yaml/env 互不读取；单实例形态=消费实例选择器；双实例形态（②）下两 app 实例各持己值（A=shared / B=host）。

### 1.3 net-discover 发现器（需求细化）
- 持续监控=配置化 Docker 网络列表（net_discover.networks——实态默认 [ai-infra-net, gateway-net_default]，零硬编码）：起始全量扫描+docker events（只读 socket）事件触发增量；列表变更 make reload 生效。
- 名录=「容器名称→IP」映射（逐网络聚合）+宿主条目（name=host、ip=宿主 LAN 全出网 IP 集——实态 10.22.67.214 等，零硬编码零单 IP 假设）：供 caddy 按名反代（容器名/宿主名=路由标识，IP=上游）。
- 产出：名录 JSON+反代段（BEGIN/END 标记勿手改）→ 卷内 app 子路径；运行期经 caddy admin API 热加载（零重启）。
- 职能收敛：单发现器纪律——旧单体 route-sync 标签发现职能并入（退役原文件）；旧单体 net-discover 内 ET toml 中转段剥离（归 net 域，本域零涉及）。
- 双实例形态（②）：两实例 discover 各自独立监听（互不共享名录——各自卷内产物；B 实例 host 栈直测宿主条目同源等价）。

### 1.4 caddy 全模板化（渲染链）
- 模板源=Caddyfile.tmpl（{{VAR}} 形态：全局块/门端口/证书路径/站点域名）。
- 条目源=caddy_sites（gateway-app.yaml 列表条目，形态见 gateway-app.sample.yaml 注释：name/match/path/host/upstream/gate/tls）。
- 渲染链单点（scripts/render/）：Caddyfile.tmpl+caddy_sites+名录 → 种子 Caddyfile+站点片段 → 卷内 caddy 子路径。新 IP/域名=加条目（yaml 条目或名录动态条目）→ 自动渲染配套，零改码。
- 证书口径对接实态：条目 tls: gate=卷 certs/gateway-net.crt（SAN 全覆盖 LAN/ET/gateway-net.lan）；tls: ts=卷 certs-ts/ts.crt（TS 官方——按实例各自 MagicDNS 域名；条件产物判据见 §1.2.2）。
- 静态/动态双轨保留：静态轨=caddy_sites 渲染片段；动态轨=discover 反代段（勿手改标记区）。

## 2 范围边界（gateway-net vs gateway-app）

| 域 | 成员 | 职责 |
|---|---|---|
| gateway-net | tailscale / easytier / cloudflared | 纯网络准备与维持：双实例三门打通+探针；双卷产出（证书/状态表/门地址） |
| gateway-app（本方案） | caddy / discover | 服务面：三门 serving+按名反代+容器/宿主发现；homepage 挂起 |

- 边界判据：net 产出=app 消费输入（§1.2.2）；app 不读 net 配置（只读卷产物）；net 不消费 app 任何产物（net 侧既定口径维持）。
- 双域交接唯一点=对应实例数据卷（net 写 / app 只读）。
- **零重叠核验（双实例对双实例——名称空间全 distinct）**：

| 资源 | net 侧实态 | app 侧（方案②口径） | 判定 |
|---|---|---|---|
| compose 项目 | gateway-net / gateway-net-host | gateway-app / gateway-app-host | distinct ✓ |
| 容器 | gateway-net / gateway-net-host | gateway-app / gateway-app-host | distinct ✓ |
| 数据卷 | gateway-net-data / gateway-net-host-data | gateway-app-data / gateway-app-host-data | distinct ✓（net 卷 app 只 :ro 挂载消费） |
| docker.sock | 不挂载（发现归 app 域——net 矩阵口径） | app 唯一 bind（:ro） | 互补零重叠 ✓ |
| 消费卷挂载 | — | gateway-net-data(-host-data) :ro 单挂载 | 只读消费零写回 ✓ |

- 跨域全链编排不归本方案单方（三门 200 端到端=双域联调项）；app 自身编排=顶层 Makefile 命令流（A 链+B 链若拍板②）。

## 3 目录树全景（per 服务自包含）

```
solutions/gateway-app/
├── Makefile                            ← 总薄层：A 链 config/env/up/check/reload/down/logs 七目标（证书目标裁撤——证书=net 产出卷消费）+B 链 *-host 目标族（若拍板②）+MODE 形态选择
├── gateway-app.sample.yaml             ← 配置单源模板（唯一模板；逐项注释；直接值空串占位；实件 gitignore）
├── README.md                           ← 命令流使用说明（快速开始/命令表/B 链/单服务运维）
├── scripts/                            ← 独立脚本目录（分类=config/render/orchestrate/check；render 为 app 域渲染类——分类纪律同 net 侧，零散落顶层）
│   ├── config/
│   │   └── env-render.py               ← 配置渲染类（双实例参数化——同款 net 形态）：env-render.py <gateway-app.yaml> <out.env> [shared|host]；net_discover.net_mode/端口/域名/网络列表/站点条目序列化；零凭据键零 toml 解析
│   ├── render/
│   │   ├── Caddyfile.tmpl              ← caddy 全模板源（{{VAR}} 形态）
│   │   └── caddy-render.py             ← 渲染链单点：tmpl+caddy_sites+名录 → 种子 Caddyfile+片段 → 卷
│   ├── orchestrate/
│   │   ├── app-up.sh                   ← up 序列（双实例参数化 shared|host）：.env 校验→种子渲染→compose up（discover 先/caddy 后序引导）
│   │   └── app-reload.sh               ← reload 序列（重渲染→强制重建）
│   └── check/
│       └── gateway-app-check.sh        ← 总检（双实例参数化——NET_CT_NAME 同款覆写）：容器态+双服务探针+卷消费态汇总 → 卷内 logs 子路径
├── compose/
│   ├── docker-compose.yml              ← 单容器 gateway-app 编排（shared 默认：net 消费卷 :ro+gateway-app-data+唯一 docker.sock ro bind）
│   ├── compose.host.yml                ← host override 叠加层（network_mode: host——B 实例形态）
│   └── compose.host-override.yml       ← B 实例专用叠加层（容器名 gateway-app-host/卷名 gateway-app-host-data distinct——同款 net 模式）
├── docs/
│   ├── design.md                       ← 本文档（架构/消费契约/边界/目录/规范/文件列表/输入输出/凭据来源）
│   ├── plan.md                         ← 实施阶段/种子时序链判据/验证矩阵（含双实例联调项）
│   └── migration.md                    ← 从 gateway 拆出映射/与 net 零重叠核验/验收清单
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

- compose 三件套对齐 net 实态：docker-compose.yml（基础）+compose.host.yml（network_mode: host）+compose.host-override.yml（B 实例容器/卷名 distinct）；.env/.env.host=渲染产物 gitignore（零 .env.example）。

## 4 规范集

### 4.1 命名规范（同 net 侧）
- conf=supervisord-<服务名>.conf（每服务一 conf）；检测=<服务名>-check.sh；总检=gateway-app-check.sh；Makefile 目标=服务名前缀（caddy-check / discover-check）；B 链目标=`*-host` 后缀（同款 net 双链）。
- 配置=gateway-app.sample.yaml（sample 可入库；实件 gateway-app.yaml gitignore）。
- 脚本=功能命名——零阶段临时词，命名一次到位不再改。

### 4.2 Makefile 零逻辑（同 net 侧）
- 每目标一行 shell 调用（调用 scripts/ 下脚本）；python 逻辑独立脚本文件；禁内联业务逻辑。

### 4.3 挂载与卷设计（零 bind 或最小——双实例口径）
- 消费卷（每实例一份，:ro 单挂载）：A=gateway-net-data、B（若拍板②）=gateway-net-host-data——容器内 /mnt/net-data 设计命名（certs/certs-ts/reports 子路径只读消费；shared-conf 预留零消费）。
- 产物卷（每实例一份）：A=gateway-app-data、B=gateway-app-host-data——容器内 /mnt/app-data 设计命名（caddy 渲染产物/discover 名录/双服务日志/总检报告；root 产物入卷）。
- 唯一 bind（最小集）=/var/run/docker.sock:ro（发现器只读必需）；除此之外零 bind。单挂载禁双（同一产物零 bind+卷双路径）。
- 宿主零 runtime/ 目录、零宿主本地产物路径——root 权限污染/宿主路径耦合/多机漂移三问题随产物入卷消除（论证同 net v7）；旧单体 chown sweep 职能随 bind 消失而裁撤。

### 4.4 配置单源模板+net_discover.net_mode（NET_MODE 收编）
- 链路：gateway-app.sample.yaml（唯一模板）→ `make config` 副本 gateway-app.yaml（gitignore）→ 需求方填写 → env-render.py（双实例参数化）→ compose/.env（A）与 compose/.env.host（B）→ compose env 注入容器。
- .env 键集（app 域，零凭据键）：IMAGE / LAN_PORT / NET_MODE（←net_discover.net_mode）/ SITE_DOMAIN / DISCOVER_NETWORKS（网络列表序列化）/ CADDY_SITES（站点条目 JSON 序列化）/ HOST_LAN_IPS（宿主 LAN 全出网 IP 集——宿主侧采集）。
- **net_discover.net_mode**（NET_MODE 收编——net-discover 独立配置项）：shared=消费实例 A（gateway-net-data 卷）/ host=消费实例 B（gateway-net-host-data 卷）。单实例形态=实例选择器（切换=reload 重挂）；双实例形态（②）下 A 渲染 .env（shared）/B 渲染 .env.host（host）各持己值——实例参数化渲染同款 net env-render.py 形态。
- 零 .env.example（理由同 net v7：变量清单=sample 逐项注释，双模板=双事实源漂移）。

### 4.5 模式切换（shared 默认，host override——B 链同款 net）
- A 实例（shared）：桥接网 netns——LAN 门经 compose 端口映射（LAN_PORT→443）；上游可达性=经 compose external 网络加入 gateway-net_default 或经宿主路由（实施轮 compose 落定）。
- B 实例（host）：compose.host.yml 叠加 network_mode: host——caddy 直绑宿主栈（443/LAN_PORT），三门地址=宿主 LAN IP / gateway-host MagicDNS / 10.126.126.12。
- 切换/起停命令：`make up`（A）/ `make up-host`（B，若拍板②）（零文件改写）；单服务调试=`docker exec gateway-app supervisorctl -c <对应 conf> restart <program>`。

### 4.6 启动依赖顺序（种子先行零报错）
- 容器级：gateway-app depends_on gateway-net（net 在场=卷产出在前；net 双实例实态已并发运行——消费前提恒满足）。
- 容器内序引导（entrypoint-app.sh）：discover 实例先起 → 起始全量渲染（名录+反代段）→ 渲染链种子产物在位判据（名录非空+种子 Caddyfile 在卷且可解析）→ caddy 实例后起（加载种子配置）。
- 种子先行零报错：任一前置缺失=拦截报错显式失败（零空配置启动、零缺文件循环刷屏）；运行期 discover 事件触发重渲染+caddy admin API 热加载（零重启）。
- 双实例形态（②）：两实例序引导互不相干（各自容器各自卷）——跨实例零共享零干扰（同款 net 隔离矩阵口径）。

## 5 文件命名与文件列表（需求方审核用——逐文件表）

### 5.1 顶层文件
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| Makefile | 命令流薄层：A 链 config/env/up/check/reload/down/logs 七目标（证书目标裁撤——证书=net 产出卷消费）+B 链 env-host/up-host/reload-host/down-host/logs-host/check-host（若拍板②）；每目标一行调用 | 人工 `make <目标>` | scripts/ 各脚本 / compose 引擎 |
| gateway-app.sample.yaml | 配置单源模板（键：image/https_host_port/site_domain/net_discover{net_mode,networks,host_entries}/caddy_sites/homepage 挂起注记段） | `make config` 副本为 gateway-app.yaml（需求方填写） | scripts/config/env-render.py |
| README.md | 命令流使用说明（快速开始/命令表/B 链/单服务运维） | 人工 | 人工 |

### 5.2 scripts/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| config/env-render.py | 双实例参数化 yaml → compose/.env(.host)（零凭据键零 toml 解析；HOST_LAN_IPS 宿主侧采集） | Makefile env / env-host 目标 | compose |
| render/Caddyfile.tmpl | caddy 全模板源（{{VAR}}） | caddy-render.py | 渲染链 |
| render/caddy-render.py | 种子 Caddyfile+片段渲染（tmpl+caddy_sites+名录单点） | app-up.sh / 容器内 discover 事件触发 | caddy |
| orchestrate/app-up.sh | up 序列（双实例参数化：.env 校验→种子渲染→序引导 compose up） | Makefile up / up-host 目标 | 全链部署流程 |
| orchestrate/app-reload.sh | reload 序列（重渲染→强制重建） | Makefile reload / reload-host 目标 | 配置/条目热生效 |
| check/gateway-app-check.sh | 总检（容器态/caddy-check/discover-check/卷消费态汇总 → 卷内 logs 子路径；NET_CT_NAME 覆写同款 net） | Makefile check / check-host 目标 | 终端+卷内报告 |

### 5.3 compose/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| docker-compose.yml | 单容器 gateway-app 编排（shared 默认；net 消费卷 :ro+gateway-app-data+唯一 docker.sock ro bind） | Makefile A 链目标 | docker compose 引擎 |
| compose.host.yml | host override 叠加层（network_mode: host） | B 链目标（若拍板②） | docker compose 引擎 |
| compose.host-override.yml | B 实例专用叠加层（容器名 gateway-app-host/卷名 gateway-app-host-data） | B 链目标（若拍板②） | docker compose 引擎 |

### 5.4 services/caddy/
| 文件 | 作用 | 被谁调用 | 消费方 |
|---|---|---|---|
| Makefile | 本服务 start/reload/stop/restart/check（一行调用） | 人工 / 顶层 Makefile | supervisorctl -c supervisord-caddy.conf |
| supervisord-caddy.conf | caddy 单 program（独立 socket） | compose entrypoint | 容器内进程管理（单服务重启隔离） |
| caddy-check.sh | 三门 serving 探针（LAN/TS/ET 站点可达+证书在位——certs-ts 条件产物如实报）+反代抽样 | 本目录 Makefile check；scripts/check/gateway-app-check.sh | 终端+汇总 |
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
| design.md | 架构/消费契约（双实例实态）/边界/目录/规范/文件列表/输入输出/凭据来源（本文档） | 人工/PR 审核 | 需求方+实施方 |
| plan.md | 实施阶段/种子时序链判据/验证矩阵（含双实例联调项） | 人工/PR 审核 | 实施方 |
| migration.md | 从 gateway 拆出映射/与 net 零重叠核验/验收清单 | 人工/PR 审核 | 实施方 |

## 6 每服务输入输出说明（按实例/模式分述）

### 6.0 模式口径
- **A 实例（shared）**：compose 桥接网 netns——服务接口在容器侧（同网容器按名互达；宿主经端口映射可达）。
- **B 实例（host，若拍板②）**：network_mode: host——服务直接用宿主网络栈（端口在宿主侧，宿主零 NAT 直达）。

### 6.1 discover
- 配置项：networks（yaml net_discover.networks → .env DISCOVER_NETWORKS——实态默认 [ai-infra-net, gateway-net_default]）；host_entries（宿主条目开关，缺省 true）；net_mode（实例选择——§4.4）；DOCKER_SOCKET（容器内恒 /var/run/docker.sock:ro）。
- 输入（A/B 同构）：docker.sock 只读（events/inspect API——events 过滤按配置列表，零硬编码）；HOST_LAN_IPS（.env 传导——宿主侧 env-render 以 hostname -I 全集采集，两实例同源零探测分歧）；网络列表配置；消费卷（net 状态表旁证可选）。
- 输出（A/B 同构，各自卷）：名录 JSON+反代段 → 本实例产物卷子路径；事件触发重渲染+caddy admin API 热加载（单容器同 netns——localhost:2019 两实例形态均直达）。

### 6.2 caddy
- 配置项：LAN_PORT / net_discover.net_mode / SITE_DOMAIN / caddy_sites（渲染链消费）；证书路径=渲染 VAR（卷消费路径，零 yaml 键）。
- 输入（A/B 同构）：种子 Caddyfile+片段（渲染链产物）；本实例消费卷的 certs（SAN 覆盖 LAN IP+本实例 ET IP+gateway-net.lan）与 certs-ts（本实例 MagicDNS 域名官方证书——条件产物）；名录（上游按名解析）；门地址（network-status.json url 键）。
- **A 实例（shared）输出**：容器 netns 内 443——LAN 门经 compose 端口映射（LAN_PORT→443）宿主外可达；TS 门=gateway MagicDNS 域名站点（certs-ts 官方证书，条件产物）；ET 门=10.126.126.11 站点（certs 门证书）；上游=同网容器按名解析（名录）。
- **B 实例（host）输出**：443+LAN_PORT 直绑宿主栈——LAN 门=宿主 LAN IP（实态 10.22.67.214）；TS 门=gateway-host MagicDNS 域名站点；ET 门=10.126.126.12 站点；按名反代（名录路由：容器名/宿主名 → IP 上游——宿主条目经 HOST_LAN_IPS）。

## 7 凭据来源章

| 消费项 | 来源 | app 侧获取方式 |
|---|---|---|
| certs（门证书——SAN 实态：DNS:gateway-net.lan+IP:10.22.67.214+IP:10.126.126.11/.12 toml 驱动） | net 侧 cert-gen.sh（双实例参数化——各自卷 /data/certs） | 卷 gateway-net-data(-host-data) :ro 只读消费——零生成零续期动作 |
| certs-ts（TS 官方证书——两域名 gateway/gateway-host 各自成对） | net 侧 tailscale cert（按 MagicDNS 名） | 同上——条件产物：在场才消费（A 实例实态空=如实报未在位） |
| network-status / 门地址 | net 侧 prep（reports/network-status.json 逐门 {gate,status,url,reason,hint}） | 同上——对端文件缺失=不就绪报错（零默认值兜底） |
| EASYTIER_IP | net 侧 toml 派生链（et-toml-derive→bind ro→tun→SAN/状态表） | 卷内双源消费（状态表 url+证书 SAN IP 项）——零 toml 解析 |
| gateway-app 自有凭据 | 无 | 本方案零凭据键——sample 空串占位纪律备用：未来新增凭据键一律直接值空串占位+实件 gitignore+env 传导零回显（同 net §7 通用纪律） |

- 通用纪律：真值只落 gateway-app.yaml（gitignore）；sample 零真值；.env(.host) 为渲染产物 gitignore；全链零入库零回显。
