# gateway-app

> 服务平面网关本体（caddy 三门 serving+按名反代+net-discover 发现器+NET 状态页面）——命令流（compose 薄层形态）。
> v3（2027-01-01，消费形态②定稿+NET 状态页面轮）：消费形态②双实例镜像经需求方拍板定稿（A 链+B 链全量）；新增 /net/* 状态页面（发现器渲染刷新——静态直出）。
> 文档先行轮：本 README 随方案文档交付；实施轮同 PR 派发（需求方审计划通过后）——做好跑起来供需求方远程验收。
> 设计/实施/迁移细节见 [docs/design.md](docs/design.md) / [docs/plan.md](docs/plan.md) / [docs/migration.md](docs/migration.md)。

## 前置

- gateway-net 双实例实态在场（消费前提）：
  | 实例 | 形态 | 容器 | 数据卷 | TS 节点 | ET |
  |---|---|---|---|---|---|
  | A | shared | gateway-net | gateway-net-data | gateway | easytier-a@10.126.126.11 |
  | B | host | gateway-net-host | gateway-net-host-data | gateway-host | easytier-b@10.126.126.12 |
- 消费形态：**②双实例镜像（已拍板定稿）**——gateway-app（shared 消费 A 卷）+gateway-app-host（host 消费 B 卷）对称复刻 net 双链（design.md §1.2.3）。
- 配置唯一源：gateway-app.sample.yaml 复制为 gateway-app.yaml（gitignore）后填写——零凭据键（证书/网络状态/门 IP 全部卷只读消费）。

## 快速开始

```
make config            # 生成 gateway-app.yaml（sample 副本——按注释填写 net_discover 键族等）
make env               # 渲染 compose/.env（零凭据键；net_mode/网络列表/站点条目序列化）
make up                # A 实例全自动（种子时序链：discover 先起→名录/页面/种子渲染→caddy 后起）
make env-host && make up-host   # B 实例独立栈（②定稿）
make check && make check-host   # 双实例总检
```

## 命令流

### A 链

| 命令 | 做什么 | 预期输出 | 排障 |
|---|---|---|---|
| `make config` | 生成 gateway-app.yaml（sample 副本；已存在即不动） | 「已就绪」 | 文件在别处=`CONFIG_YAML=路径` 显式传入 |
| `make env` | gateway-app.yaml → compose/.env（零凭据键；HOST_LAN_IPS 宿主侧采集） | 「渲染完成（N 键）」 | yaml 缺失=先 make config |
| `make up` | 一命令全自动：种子时序链（discover 先起→名录/NET 页面首版/种子 Caddyfile 渲染→在位判据→caddy 后起） | 双 supervisord 实例 status 双 RUNNING | 消费卷缺失=显式报错（net 侧先在场）；判据见 docs/plan.md §3 |
| `make check` | 总检：容器态+caddy-check（三门 serving/反代抽样//net 页面可达）+discover-check（名录新鲜度/页面产物新鲜度） | 全绿汇总（报告落卷内 logs 子路径） | 分项定位=per 服务 Makefile check |
| `make reload` | 配置/条目改后热生效（重渲染种子→强制重建） | 同 make up | 新站点条目零改码生效（caddy_sites 加条目即配套） |
| `make logs` | 双服务日志跟随 | compose logs | 单服务日志=卷内 logs 子路径 |
| `make down` | 容器停（卷产物保留） | 停止确认 | 复用=直接 make up |
| `make help` | 命令清单 | — | — |

### B 链（②定稿——*-host 目标族，对齐 net 侧双链）

| 命令 | 做什么 | 说明 |
|---|---|---|
| `make env-host` | 渲染 compose/.env.host（host 实例强制覆写——同款 net env-render 双实例参数化） | NET_MODE=host——消费 gateway-net-host-data 卷 |
| `make up-host` | 起 B 实例（-p gateway-app-host；compose.host.yml+compose.host-override.yml 叠加——容器 gateway-app-host/卷 gateway-app-host-data distinct） | 三门=宿主 10.22.67.214 / gateway-host 域名 / 10.126.126.12 |
| `make check-host` | B 实例总检（NET_CT_NAME=gateway-app-host 覆写同款 net） | 同脚本复用 |
| `make reload-host` / `make logs-host` / `make down-host` | B 实例热生效/日志/停 | 与 A 链互不相干（跨实例零干扰） |

### 实例选择（net_discover.net_mode——NET_MODE 收编，net-discover 独立配置项）

- 键位=gateway-app.yaml `net_discover.net_mode`：`shared`=消费实例 A（gateway-net-data 卷）；`host`=消费实例 B（gateway-net-host-data 卷）。
- ②定稿形态：A 实例渲染 .env（shared）/B 实例渲染 .env.host（host）各持己值——渲染器强制覆写防误配。

## NET 状态页面（/net/*）

- 访问：`https://<入口>/net/`——B=宿主栈直达（https://10.22.67.214/net/ 或 :8000/net/）；A=共享栈（宿主/局域内经 gateway-net 容器 IP:443 或 :8000/net/ 辅助入口）——caddy file_server 静态直出（零反代零新增端口零新组件）。
- 内容：门状态（network-status.json 逐门 gate/status/url——url 为可点击链接）/TS 节点（gateway 或 gateway-host MagicDNS 名+join IP）/ET IP（10.126.126.11 / .12——状态表源）/网络清单（监控列表+每网容器数）/名录明细（容器名→IP 逐网络+宿主条目行）/页脚（实例标注 A=shared、B=host+生成时间戳）。
- 刷新：discover 启动全量+docker events 事件触发+周期兜底（缺省 60s）——静态原子替换即时生效零 reload（design.md §1.5）。
- 双实例：A/B 各自页面（各自消费卷+各自名录），页脚标注实例身份。

## 单服务运维（重启隔离）

```
docker exec gateway-app supervisorctl -c /opt/ai-infra/supervisord-discover.conf restart net-discover
docker exec gateway-app supervisorctl -c /opt/ai-infra/supervisord-caddy.conf restart caddy
docker exec gateway-app-host supervisorctl -c /opt/ai-infra/supervisord-discover.conf restart net-discover   # B 实例
```

- 双实例（caddy/discover）独立 socket——restart net-discover 零影响 caddy，反之亦然（docs/plan.md P5 判据）。
- per 服务 Makefile：services/caddy/ 与 services/discover/ 各含 start/reload/stop/restart/check 五目标（零逻辑一行调用）。

## 目录速览

| 路径 | 内容 |
|---|---|
| Makefile / gateway-app.sample.yaml / README.md | 顶层三文件（命令流薄层 / 配置单源模板 / 本文档） |
| scripts/{config,render,orchestrate,check}/ | 脚本分类目录（env 渲染·双实例参数化 / 渲染链：Caddyfile.tmpl+caddy-render+net-page.tmpl+net-page-render / up-reload 编排 / 总检） |
| compose/ | 三件套：docker-compose.yml（shared 基座）+ compose.host.yml（host 形态）+ compose.host-override.yml（B 实例 distinct 命名） |
| services/{caddy,discover}/ | per 服务自包含（Makefile+supervisord conf+脚本+check+test/） |
| docs/ | 三文档（design / plan / migration） |

## 配置指针（gateway-app.sample.yaml 逐项注释）

- `image`：CI 构建推送唯一通道（本地零构建零 push）。
- `https_host_port`：LAN 门宿主映射端口（缺省 8000）。
- `net_discover.net_mode`：消费实例选择（shared/host——NET_MODE 收编）。
- `net_discover.networks`：持续监控 Docker 网络列表（实态默认 [ai-infra-net, gateway-net_default]，零硬编码）；`net_discover.host_entries`：名录宿主条目。
- `net_discover.net_page`：NET 状态页面开关（缺省 true——渲染链自动注入 /net/* 静态条目）；`net_discover.page_refresh_seconds`：页面周期兜底刷新（缺省 60s）。
- `caddy_sites`：站点/反代条目（kind: proxy 缺省/static 直出；新 IP/域名加条目→reload 即配套，零改码；tls: gate=卷 certs 门证书 / tls: ts=卷 certs-ts TS 官方证书——条件产物）。
- homepage 挂起注记段：组件挂起——零生效键（恢复另轮需求评审，design.md §1.1）。
