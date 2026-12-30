# magpie-gw —— AI 网关方案（入口指引）

主形态=**自建镜像** `ghcr.io/<ORG>/ai-infra/magpie-gw:stable`（官方基底 digest 锁定 + Bun + 7 插件烘焙，nightly 检测官方变化自动重建——v2.2.0 §8）；回退=官方 `ghcr.io/yetone/magpie:latest`（不自建直跑）。

## 快速开始

```sh
make config                                # 1. 生成 magpie-gw.yaml（=样例副本，0600，gitignore 不入库）
$EDITOR magpie-gw.yaml                     # 2. 填 backend_api 三项（endpoint/api_key/model，零入库）
make up                                    # 3. 部署（自动注册 provider；key 走 stdin 不落 argv）
make check                                 # 4. 预检（只读：配置结构/镜像可达/网关就绪）
```

其余目标：`make down`（停容器保卷）/ `make logs` / `make certs`（TLS 用）/ `make reload`（热更新 provider 与 gateway_keys）。逐目标说明：`make help`。

配置要点（详见 `magpie-gw.sample.yaml` 逐项注释）：

- **凭据红线**：backend_api.api_key 只落本地 magpie-gw.yaml（gitignore），零入库零硬编码。
- **gateway_keys（声明式，网页与 API 共用）**：列表 `[{name, key}]`；key 填值→幂等注册为该值（同名值同=跳过，值异=换值保名）；key 留空→启动自动生成并打印一次。网页（3430）登录与 API（3425）`Authorization: Bearer <key>` 用同一把 key（值须 16+ 位，仅字母数字与 `- . _ ~`）。缺 key 经宿主端口访问=401。
- **端口**：默认零暴露 `ports: {}`（D29，出口统一走 gateway 反代）；1:1 映射预设已注释预写——取消 `# ports: {"3425": 3425, "3430": 3430}` 注释即生效。3425=gateway API（常驻）；3430=web 面板（需 `web_enable: true`）。
- **网页访问四步**：`web_enable: true` → ports 取消 1:1 预设注释（含 3430）→ `make up` → `make check` 确认端口发布实态 → 浏览器 `http://<宿主IP>:3430/?k=<key>`（key=gateway_keys 首条声明值）。
- **数据**：/config 命名卷（providers/keys/usage），换镜像不换卷。

## 测试覆盖（bats 六用例）

前置：`make up` 已部署；`bats` 已安装（宿主）。运行：

```sh
cd solutions/magpie-gw
MAGPIE_TEST_API_KEY=<真实key> bats tests/magpie-gw.bats     # 全量六用例
bats tests/magpie-gw.bats --filter '①'                      # 单用例（bats 1.5+ 支持 --filter）
```

环境变量：

| 变量 | 用途 | 默认 |
|---|---|---|
| `MAGPIE_TEST_API_KEY` | 用例②真实后端 key（env 传入零入库；缺失②必败） | 无（必填） |
| `MAGPIE_TEST_ENDPOINT` | 后端 base URL（自动归一 `/chat/completions` 后缀） | 需求方现成 API |
| `MAGPIE_TEST_MODEL` | 后端模型 id | `dots3-note-prev` |
| `MAGPIE_EXPECTED_VERSION` | 用例③钉版严校（默认只校验官方版本格式，跟随最新稳定版） | 空 |

| 用例 | 测什么 | PASS 标准 |
|---|---|---|
| ① 容器常驻 | 容器运行态 | `docker ps` 过滤 magpie-gw 状态含 `Up` |
| ② 网关路由真实调用 | 经 magpie 网关→现成 API 的 chat completion 全链路（临时 provider：add key 走 stdin→调用→rm 零残留；同 key 已被配置态注册时自动降级直呼网关） | 响应 JSON `choices[0].message.content` 非空（HTTP 200 形） |
| ③ 官方版本校验 | 容器内 `magpie --version` 输出 | 退出码 0 且匹配 `magpie v<语义版本>`；设 `MAGPIE_EXPECTED_VERSION` 时须精确匹配 |
| ④ 容器内可装软件 | Debian 13 apt 安装能力（装镜像内没有的 jq——预装 curl 不作数）+ 还原 | `jq --version` 输出 `jq-`；卸载后 `command -v jq` 不在位 |
| ⑤ 端口默认零暴露 | 默认部署零映射；ports 配置机制可用 | `docker port` 输出为空；探针容器（按名过滤用后即删）带 `-p` 后映射可见 |
| ⑥ 进程健康 | 容器内 magpie 主进程在位（模式无关：serve 纯网关 / web 面板） | `ps -ef` 可见 `/magpie serve` 或 `/magpie web`（procps 按需安装，查后还原） |

全部用例只读 API（唯一 POST=chat completion 生成调用，max_tokens=512——上游为推理模型，小预算会全耗 reasoning 致 content 缺省）。

## 自建镜像（需求方 2026-12-27 批准转正）

- 形态：官方基底 digest 锁定（`BUILD_BASE_REF`，默认锁定 2026-12-26 实测值）+ Bun 预置 + 7 插件烘焙（`@magpie-community/{opencode-zen-free-auth,opencode-zcode-auth,opencode-workbuddy-auth,opencode-trae-auth,opencode-zed-auth,page-usage}` + mu-zi-lee/magpie-our-free-model@pin a069721）+ 构建期冒烟断言（清单含全量/Bun 版本）
- 三 tag：`stable` / `stable-<yyyymmdd>`（重建才有新日期）/ `stable-magpie-v<官方版本>`（build-step.py magpie 特例锚点）
- 每日检测：`magpie-upstream-detect.yml`（cron 03:00 UTC）探测官方 latest digest → 变化 → dispatch build.yml 注入重建；不变 skip。**断裂防护**：构建红 → baseline 不更新 → 旧 stable 不动，次日再探
- 清除：`prune.yml` magpie-gw 分叉（`prune-magpie-list.py`：日期 retain-3 + 锚点保留最新 1）
- 插件持久化：烘焙落镜像 `/config`，全新命名卷首启继承；既有卷补装：`docker exec magpie-gw magpie plugin add --yes <插件名/路径>`
- 启用部署：sample 取消自建 image 注释（`ghcr.ai-infra/magpie-gw:stable`，CI 首建后可用）
