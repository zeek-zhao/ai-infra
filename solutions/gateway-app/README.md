# gateway-app

> 服务平面网关本体（caddy 三门 serving+按名反代+net-discover 发现器）——命令流（compose 薄层形态）。
> v2（2027-01-01，双实例实态对齐轮）：对齐 gateway-net 双实例并发实态（A=shared / B=host）——NET_MODE 收编 net_discover.net_mode；B 链目标族（若拍板②双实例镜像形态）。
> 文档先行轮：本 README 随方案文档交付；实现期随 P1 结构落地（docs/plan.md）。
> 设计/实施/迁移细节见 [docs/design.md](docs/design.md) / [docs/plan.md](docs/plan.md) / [docs/migration.md](docs/migration.md)。

## 前置

- gateway-net 双实例实态在场（消费前提）：
  | 实例 | 形态 | 容器 | 数据卷 | TS 节点 | ET |
  |---|---|---|---|---|---|
  | A | shared | gateway-net | gateway-net-data | gateway | easytier-a@10.126.126.11 |
  | B | host | gateway-net-host | gateway-net-host-data | gateway-host | easytier-b@10.126.126.12 |
- 消费形态三方案待需求方拍板（design.md §1.2.3；推荐②双实例镜像）——①/③为单实例形态（仅 A 链命令）；②为双实例形态（A 链+B 链全量）。
- 配置唯一源：gateway-app.sample.yaml 复制为 gateway-app.yaml（gitignore）后填写——零凭据键（证书/网络状态/门 IP 全部卷只读消费）。

## 快速开始

```
make config            # 生成 gateway-app.yaml（sample 副本——按注释填写 net_discover.net_mode 等）
make env               # 渲染 compose/.env（零凭据键；net_mode/网络列表/站点条目序列化）
make up                # 一命令全自动（A 实例——种子时序链：discover 先起→渲染→caddy 后起）
make check             # 总检：容器态+caddy-check+discover-check+卷消费态
# （若拍板②双实例形态）make env-host && make up-host   # B 实例独立栈
```

## 命令流

### A 链（全形态通用）

| 命令 | 做什么 | 预期输出 | 排障 |
|---|---|---|---|
| `make config` | 生成 gateway-app.yaml（sample 副本；已存在即不动） | 「已就绪」 | 文件在别处=`CONFIG_YAML=路径` 显式传入 |
| `make env` | gateway-app.yaml → compose/.env（零凭据键；HOST_LAN_IPS 宿主侧采集） | 「渲染完成（N 键）」 | yaml 缺失=先 make config |
| `make up` | 一命令全自动：种子时序链（discover 先起→名录/种子 Caddyfile 渲染→在位判据→caddy 后起） | 双 supervisord 实例 status 双 RUNNING | 消费卷缺失=显式报错（net 侧先在场）；判据见 docs/plan.md §3 |
| `make check` | 总检：容器态+caddy-check（三门 serving/反代抽样）+discover-check（名录新鲜度/网络可见） | 全绿汇总（报告落卷内 logs 子路径） | 分项定位=per 服务 Makefile check |
| `make reload` | 配置/条目改后热生效（重渲染种子→强制重建） | 同 make up | net_discover.net_mode 切换消费实例=改值+reload（①/③形态） |
| `make logs` | 双服务日志跟随 | compose logs | 单服务日志=卷内 logs 子路径 |
| `make down` | 容器停（卷产物保留） | 停止确认 | 复用=直接 make up |
| `make help` | 命令清单 | — | — |

### B 链（若拍板②双实例镜像形态——*-host 目标族，对齐 net 侧双链）

| 命令 | 做什么 | 说明 |
|---|---|---|
| `make env-host` | 渲染 compose/.env.host（host 实例强制覆写——同款 net env-render 双实例参数化） | NET_MODE=host——消费 gateway-net-host-data 卷 |
| `make up-host` | 起 B 实例（-p gateway-app-host；compose.host.yml+compose.host-override.yml 叠加——容器 gateway-app-host/卷 gateway-app-host-data distinct） | 三门=宿主 10.22.67.214 / gateway-host 域名 / 10.126.126.12 |
| `make check-host` | B 实例总检（NET_CT_NAME=gateway-app-host 覆写同款 net） | 同脚本复用 |
| `make reload-host` / `make logs-host` / `make down-host` | B 实例热生效/日志/停 | 与 A 链互不相干（跨实例零干扰） |

### 实例选择（net_discover.net_mode——NET_MODE 收编，net-discover 独立配置项）

- 键位=gateway-app.yaml `net_discover.net_mode`：`shared`=消费实例 A（gateway-net-data 卷）；`host`=消费实例 B（gateway-net-host-data 卷）。
- ①/③单实例形态：改值+`make reload` 即切换消费实例（重挂对应卷重渲染，零文件改写）。
- ②双实例形态：两实例各持己值（A 渲染 .env=shared / B 渲染 .env.host=host——渲染器强制覆写防误配）。

## 单服务运维（重启隔离）

```
docker exec gateway-app supervisorctl -c /opt/ai-infra/supervisord-discover.conf restart net-discover
docker exec gateway-app supervisorctl -c /opt/ai-infra/supervisord-caddy.conf restart caddy
# （B 实例若②）docker exec gateway-app-host supervisorctl -c /opt/ai-infra/supervisord-discover.conf restart net-discover
```

- 双实例（caddy/discover）独立 socket——restart net-discover 零影响 caddy，反之亦然（docs/plan.md P5 判据）。
- per 服务 Makefile：services/caddy/ 与 services/discover/ 各含 start/reload/stop/restart/check 五目标（零逻辑一行调用）。

## 目录速览

| 路径 | 内容 |
|---|---|
| Makefile / gateway-app.sample.yaml / README.md | 顶层三文件（命令流薄层 / 配置单源模板 / 本文档） |
| scripts/{config,render,orchestrate,check}/ | 脚本分类目录（env 渲染·双实例参数化 / Caddyfile 模板化渲染链 / up-reload 编排 / 总检） |
| compose/ | 三件套：docker-compose.yml（shared 默认）+ compose.host.yml（host 形态）+ compose.host-override.yml（B 实例 distinct 命名） |
| services/{caddy,discover}/ | per 服务自包含（Makefile+supervisord conf+脚本+check+test/） |
| docs/ | 三文档（design / plan / migration） |

## 配置指针（gateway-app.sample.yaml 逐项注释）

- `image`：CI 构建推送唯一通道（本地零构建零 push）。
- `https_host_port`：LAN 门宿主映射端口（缺省 8000）。
- `net_discover.net_mode`：消费实例选择（shared/host——NET_MODE 收编）。
- `net_discover.networks`：持续监控 Docker 网络列表（实态默认 [ai-infra-net, gateway-net_default]，零硬编码）；`net_discover.host_entries`：名录宿主条目。
- `caddy_sites`：站点/反代条目（新 IP/域名加条目→reload 即配套，零改码；tls: gate=卷 certs 门证书 / tls: ts=卷 certs-ts TS 官方证书——条件产物）。
- homepage 挂起注记段：组件挂起——零生效键（恢复另轮需求评审，design.md §1.1）。
