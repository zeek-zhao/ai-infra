# gateway-app

> 服务平面网关本体（caddy 三门 serving+按名反代+net-discover 发现器）——八命令流（compose 薄层形态）。
> 文档先行轮（v1）：本 README 随方案文档交付；实现期随 P1 结构落地（docs/plan.md）。
> 设计/实施/迁移细节见 [docs/design.md](docs/design.md) / [docs/plan.md](docs/plan.md) / [docs/migration.md](docs/migration.md)。

## 前置

- gateway-net 在场：gateway-net-data 卷产出（certs / certs-ts / network-status / EASYTIER_IP）——app 只读消费（design.md §1.2）。
- 配置唯一源：gateway-app.sample.yaml 复制为 gateway-app.yaml（gitignore）后填写——零凭据键（证书/网络状态/门 IP 全部卷消费）。

## 快速开始

```
make config            # 生成 gateway-app.yaml（sample 副本——按注释填写）
make env               # 渲染 compose/.env（零凭据键；NET_MODE/网络列表/站点条目序列化）
make MODE=shared up    # 一命令全自动（缺省 MODE=shared；种子时序链：discover 先起→渲染→caddy 后起）
make check             # 总检：容器态+caddy-check+discover-check+卷消费态
```

## 八命令流

| 命令 | 做什么 | 预期输出 | 排障 |
|---|---|---|---|
| `make config` | 生成 gateway-app.yaml（sample 副本；已存在即不动） | 「已生成/已存在: gateway-app.yaml」 | 文件在别处=`CONFIG_YAML=路径` 显式传入 |
| `make env` | gateway-app.yaml → compose/.env（零凭据键；HOST_LAN_IPS 宿主侧采集） | 「渲染完成（N 键）」 | yaml 缺失=❌ 先 make config |
| `make up` | 一命令全自动：种子时序链（discover 先起→名录/种子 Caddyfile 渲染→在位判据→caddy 后起） | 双 supervisord 实例 status 双 RUNNING | gateway-net 不在场=显式报错（先起 net 侧）；判据细节见 docs/plan.md §3 |
| `make check` | 总检：容器态+caddy-check（三门 serving/反代抽样）+discover-check（名录新鲜度/网络可见） | 全绿汇总（报告落卷内 logs 子路径） | 分项定位=per 服务 Makefile check |
| `make reload` | 配置/条目改后热生效（重渲染种子→强制重建） | 同 make up | 新站点条目零改码生效（caddy_sites 加条目即配套） |
| `make logs` | 双服务日志跟随 | compose logs | 单服务日志=卷内 logs 子路径 |
| `make down` | 容器停（卷产物保留——保留口径见 docs/plan.md 验证矩阵） | 停止确认 | 复用=直接 make up |
| MODE 形态选择 | `make MODE=shared up`（缺省，桥接网+端口映射）`make MODE=host up`（宿主栈直绑 443/LAN_PORT 三门） | 形态随值切换（零文件改写） | app/net 形态独立互不约束（design.md §4.5） |

（附：`make help` 列命令清单；证书无独立目标——certs/certs-ts 全部 gateway-net-data 卷 :ro 消费。）

## 单服务运维（重启隔离）

```
docker exec gateway-app supervisorctl -c /opt/ai-infra/supervisord-discover.conf restart net-discover
docker exec gateway-app supervisorctl -c /opt/ai-infra/supervisord-caddy.conf restart caddy
```

- 双实例独立 socket——restart net-discover 零影响 caddy，反之亦然（docs/plan.md P5 判据）。
- per 服务 Makefile：services/caddy/ 与 services/discover/ 各含 start/reload/stop/restart/check 五目标（零逻辑一行调用）。

## 目录速览

| 路径 | 内容 |
|---|---|
| Makefile / gateway-app.sample.yaml / README.md | 顶层三文件（八命令流薄层 / 配置单源模板 / 本文档） |
| scripts/{config,render,orchestrate,check}/ | 脚本分类目录（env 渲染 / Caddyfile 模板化渲染链 / up-reload 编排 / 总检） |
| compose/ | docker-compose.yml（shared 默认）+ compose.host.yml（host override） |
| services/{caddy,discover}/ | per 服务自包含（Makefile+supervisord conf+脚本+check+test/） |
| docs/ | 三文档（design / plan / migration） |

## 配置指针（gateway-app.sample.yaml 逐项注释）

- `image`：CI 构建推送唯一通道（本地零构建零 push）。
- `https_host_port`：LAN 门宿主映射端口（缺省 8000）。
- `NET_MODE`：app 自有独立形态键（shared 缺省 / host）。
- `discover.networks`：持续监控 Docker 网络列表（配置化零硬编码）；`discover.host_entries`：名录宿主条目。
- `caddy_sites`：站点/反代条目（新 IP/域名加条目→reload 即配套，零改码）。
- homepage 挂起注记段：组件挂起——零生效键（恢复另轮需求评审，design.md §1.1）。
