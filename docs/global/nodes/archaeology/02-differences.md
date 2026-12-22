# 02 · 差异对比与迁移映射

## 第一部分 · 按族差异

### 1.1 `docker/ubuntu22` vs `docker/ubuntu24.04`（同构前代/现役）

| 文件 | 实质差异（`diff -rq` 全部不同；按内容归纳） |
|---|---|
| `Dockerfile.base` | 69 行差异。24 版新增：deb822 `ubuntu.sources` 兼容（22 版仅传统 sources.list）；**强依赖削减**——`bsdmainutils`/`checkinstall`/`nmap`/`socat`/`cvs`/`python2`/`python3-distutils`/`libncurses5-dev` 等 26 项降级为 `OPTIONAL_PACKAGES` 探测式可选（apt-cache 判存在再装）；24 版剔除 22 版部分包。 |
| `Dockerfile.tool` | 6 行差异。omz 插件清单微调（24 版含 fzf/zsh-syntax-highlighting 等 10 项）；Node 24 版走 nvm v0.39.7。 |
| `Dockerfile.dev` | 21 行差异。24 版 Maven 增 **huaweicloud→archive.apache.org→apt 三级回退**；`create_dev_user` 调用被注释；Gradle/Maven 下载源微调。 |
| `Dockerfile.cpp` | 仅 `ARG BASE_IMAGE` 两行；LABEL 均仍写 "Ubuntu 22.04"（复制遗留，24 版未改）。 |
| go/python/java/rust/hexo/fullstack | 均仅 `ARG BASE_IMAGE` 两行差异。 |
| `user.sh` | **完全相同**。 |
| `dev-local.sh` | 22 版无，24 版独有。 |

结论：该族是"一个谱系两代发布"，语言子集靠 `ARG BASE_IMAGE` 换底，**参数化程度低**（本地 tag `ubuntu24_base:latest`/`ubuntu24_tool:latest`，违反 cnb 体系的 digest 锁定纪律——这是新分层规划要解决的核心痛点之一）。

### 1.2 `ai-docker` ↔ `cnb-ai-docker` 同名方案对应

| 方案 | ai-docker（GitHub/GHCR） | cnb-ai-docker（CNB/`docker.cnb.cool`） | 关系判定 |
|---|---|---|---|
| devbox-ssh | `Dockerfile.app` 单层（FROM 冻结 v20 base digest）+ 旧 `dockerfiles/Dockerfile.{base,core,toolchain}`（仅存标签） | **四层实装** `layers/{core,toolchain,base,ssh}` + 聚合薄壳；基底已切 `ubuntu:26.04` | cnb 版为**重写升级**，吸收 ai-docker 分层思想 |
| devbox-dsh | `dockerfiles/Dockerfile.{tools,dsh}`（121 行 dsh 层 + Chrome/playwright 工具层）+ 149 行 compose | `Dockerfile` 9 行 M1 骨架（alpine 占位，M2 待锁基座） | **功能迁移中**：ai-docker 是完成态参考，cnb 版骨架待填 |
| devbox-gw | `dockerfiles/Dockerfile.gw`（TS sidecar + gw 脚本） | 已删除（网关统一由 `gateway` 方案承载） | **被吸收/下线** |
| magpie-gw | `dockerfiles/Dockerfile.{plugins,final}` + `magpie/Dockerfile`（三轨：插件种子/烘焙 final/单文件双阶段） | 单文件 44 行（上游 digest + 默认副本 + volume-init，nonroot） | cnb 版**简化收敛**，CI nightly 烘焙职责由 cnb workflow 承接 |
| mcp-gw | 单文件 121 行（24.04）+ 分层 7 件（双轨） | 单文件 80 行（**26.04**，apt cache mount，四站合一） | cnb 版**精简升级**：分层双轨在 cnb 侧未保留 |
| gateway | 无（网关散在 devbox-gw/magpie caddy） | 独立方案 66 行（xray/cloudflared/tailscale 预下载 + Caddy + bats） | **新能力**，仅 cnb 版 |
| deploy-suite/deploy-kit | `common/deploy/Dockerfile.suite`（66 行，24.04） | `deploy-kit/Dockerfile`（34 行，docker:27-cli） | 同职能两代：cnb 版换 alpine+docker CLI 基座，轻量化 |

### 1.3 archive 标签覆盖关系

- `dvbox-ssh`（scaffold）→ 改名 `devbox-ssh`（v20 rebuild）→ `devbox-ssh-v21` → 现 main 的 `Dockerfile.app` + 冻结 v20 base；四代同堂，仅标签可考。
- `mcp-suite`（12 标签中含 `archive/feat/mcp-suite`）→ 改名 `mcp-gw`；分层 7 件套从 mcp-suite 平移而来，main 上以 `dockerfiles/` 保留。
- `devbox`（v1.0.0，644 行单文件）→ `devbox/layered/` 抽取（ts-magpie-arch）→ 拆为 `devbox-ssh` + `devbox-dsh` + `devbox-ts` 三方案 → ts 归入 gw sidecar。
- `repo-mirror-sync`（仅 `devbox-1.0.0`）→ mirror 职能后由 `mirror-sync.yml` CI 承接，三个 Dockerfile（toolchain/block/fused）属未落地设计稿。
- `r-v28rc`（2026-12-18）与 main 零差异 → main 的发布候选标记，非独立资产。

## 第二部分 · 跨族风险表

| # | 风险 | 影响面 | 处置建议 |
|---|---|---|---|
| R1 | 本地 `ubuntu24_*:latest` 浮动 tag、无 digest 锁定 | docker/ 全族 | 迁移到 L0–L5 体系时统一 digest 锁定 |
| R2 | 26.04 已下线包：`python2`、`python3-distutils`、`libncurses5(-w5)-dev`、`iptraf`（实测 none；详见 03 §7） | docker/ base 迁移 | 从强依赖/可选清单剔除；`iptraf-ng` 替代 iptraf（已实测可用） |
| R3 | `Dockerfile.jenkins_slave` 硬编码弱口令 `123456` | devops | 迁移时改部署期随机注入（cnb 体系"配置唯一源+随机生成"纪律） |
| R4 | `Dockerfile.jenkinsfile` / 多个 devops 单行文件用 `latest`/`stable` 浮动 tag | devops | 统一 digest 登记表管理 |
| R5 | `Dockerfile.app` 末行小写 `entrypoint` 非 BuildKit 指令 | ai-docker devbox-ssh | 待确认是否为注释笔误；需实测构建验证 |
| R6 | `Dockerfile.go`/`java` LABEL 引用未定义 `${GO_VERSION}`、LABEL 仍写 "Ubuntu 22.04" | docker/ 语言子集 | 迁移时随 ARG 重构一并修正 |
| R7 | caddy/README 引用不存在的 `scripts/docker.sh` | devops | 文档失配，列为待确认 |
| R8 | ai-docker 与 cnb-ai-docker 双轨期间同一职能两套定义（mcp-gw/magpie/deploy-suite） | 维护成本 | 迁移完成后归档 ai-docker 对应方案 |

## 第三部分 · 三套旧资产 → 新分层映射（L0–L5，定义见 03 文档）

> 映射仅为**目标态蓝图**，全部"建议、待批"；不改动任何旧仓文件。

### 3.1 映射表

| 旧资产 | 新分层归属 | 处置 |
|---|---|---|
| `docker/ubuntu24.04/Dockerfile.base` 的 USTC 源/locale/TZ/CA | **L1 mirror**（源配置） | 吸收：mirror 全走 ARG，去硬编码 |
| `docker/ubuntu24.04/Dockerfile.base` 编译链/核心 apt | **L2 sys** | 吸收：OPTIONAL_PACKAGES 探测思想保留，按 26.04 实测名单重定强依赖 |
| `Dockerfile.tool` omz/Node/Go/yq/hadolint/allure + 各语言子集 | **L3 feature-***（每语言一层，版本 ARG 化） | 吸收：Node/Go/Python/Rust/Java 拆独立 feature 层；hexo/fullstack 归 feature-node 组合 |
| `user.sh` / dev 用户 / skel | **L5 app/runtime**（或 L3 feature-user） | 吸收：与 cnb `layers/base` 的 dev 用户口径统一 |
| `devops/Dockerfile.jenkins(_slave)` | L5（业务镜像，不进基座） | 保留现状，建议仅修正 R3/R4 后迁入登记表 |
| devops 15 个单行 FROM 清单 | **L0 基底登记表条目**（引用而非派生） | 保留：升级为 digest 锁定的登记（image-registry.yaml 模式） |
| `ai-docker` layered-image-build 引擎 + 内容寻址 key | **引擎层（非镜像层）** | 保留：cnb `common/layered-build` 为其精简版，二选一收敛 |
| `ai-docker mirror-sync.yml` nightly 制品（tailscale/magpie + locks） | **L4 artifact-lock** | 吸收：nightly 产物即 L4 输入 |
| `ai-docker mcp-gw 分层 7 件 + layers.yaml` | L3 组合模式的实证样例 | 吸收：extra_from/venv 隔离模式进入 feature 层规范 |
| `cnb-ai-docker` 四方案 Dockerfile | L5 app/runtime（现役，直接沿用） | **保留（现役）** |
| `cnb-ai-docker config/image-registry.yaml` + tag 纪律 | 体系规范 | **保留（现役）**，扩展 bases 登记新增 feature 层版本 |
| `solutions/mcp-suite`、`dvbox-*`、`devbox-v21`、`devbox/layered`、`repo-mirror-sync` 等仅存标签资产 | — | **历史来源**：不迁移；需要考古时 `git show <tag>:<path>` |

### 3.2 迁移建议（建议、待批）

1. **不建议把 `docker/` 现有 Dockerfile 平移改 FROM**（用户已否决平移方案）；建议按 03 文档的 L0–L5 重新组织，从 `ubuntu24.04/Dockerfile.base` 抽取"内容清单"（apt 包名/pip 包列表/omz 插件）作为 L2/L3 的包清单输入。
2. 分阶段：先建 `baseline`（L0+L1）验证 26.04 源与 locale；再 `toolchain`（按需语言子集）；devops 全家桶是否纳入 L5 由 04 文档 Q7 决策后定。
3. CI 通道建议沿用 cnb `.cnb/workflows/` + `ifModify` + registry cache 模式；本地 `dev-local.sh` 体验可在新体系提供等价脚本（建议项）。
