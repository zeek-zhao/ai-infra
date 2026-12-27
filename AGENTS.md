# AGENTS.md — ai-infra 全局 Agent 工作规范

> 生效范围：本仓库全部 AI Agent 会话（主代理与子代理）。与 `docs/global/` 需求文档冲突时以需求文档为准，本文件只做执行约束的提炼。文档命名与目录规则见 `docs/global/04-文档规范.md`。

## 1 角色与语言

1. 主代理（lead）只做方案沟通与任务编排；编码、提交、仓库操作一律派发子代理。
2. 交流、文档、提交说明一律中文；标识符英文；日期 ISO 8601（`YYYY-MM-DD`）。

## 2 仓库地图

| 路径 | 说明 |
|---|---|
| `docs/global/` | **需求唯一事实源**：`01-项目背景` / `02-开发工作流` / `03-核心库需求` / `04-文档规范` / `05-镜像体系需求`（v2.0.0） / `06-镜像体系交接` / `nodes/`（38 节点权威清单 + `archaeology/` 考古存档） |
| `docs/local/<范围ID>/` | 局部需求与设计（按需建，暂无目录）；范围 ID 与 `solutions/`、`common/` 同名 |
| `skills/<英文短名>/SKILL.md` | Agent Skills 规范 |
| `contracts/` | `errors` / `core` / `restore` / `config` / `gateway` 等契约 |
| `config/image-registry.yaml` | 基底与制品登记表（schema v2：layers 13 + artifacts 7 + mirrors 18；push_policy: ci-only） |
| `config/ports.yaml` | 端口唯一真源（schema v2：host_port 字段） |
| `docker/` | **镜像构建集中目录（需求 v2.0.0 D24）**：`Dockerfile.<节点名>` 集中放此；各节点构建所需文件放 `docker/<节点名>/` 子目录（部署期文件仍留 `solutions/<方案ID>/deploy/`） |
| `features/` | BDD 场景（实现期建立） |
| `solutions/<方案ID>/` | 3 方案实况（deploy-kit / devbox-ssh / gateway；其余组合按部署矩阵组合生成） |
| `scripts/` | 自检与 CI 辅助：`scripts/version-probe`（组件版本/浮动 tag digest 探测与登记表回写，D26/W2；`scripts/version-probe.d/fixtures/` 离线夹具） |
| `.github/workflows/` | CI（镜像构建推送唯一通道，D23） |
| `.github/ci/` | CI 辅助脚本：build-step.py / skip-check.py / preload.py（见 .github/ci/README.md） |
| `common/layered-build/` | 层/交付镜像本地构建引擎（bld_build/bld_push——push 硬闸在 bld_push，D23） |

## 3 编排与并行

1. 并行实施时主代理为每个子代理分配独立工作目录（git worktree 或独立克隆），子代理只写自己目录，跨目录改动须经主代理确认。
2. 子代理产出经主代理对照 REQ 条目与 BDD 场景验收后才算完成。
3. 提交人身份唯一：以凭据文件指定 GIT_NAME / GIT_EMAIL 为准，禁用 `--author` / `--no-verify` / `--force`。
4. 仓库管理统一 gh CLI。

## 4 硬约束（违反即返工）

1. **密钥零入库**：真实凭证不入代码、样例、文档、镜像层、日志、提交说明；样例只允许 `CHANGE_ME_*` 或 `<...>` 占位；样例区 `docs/global/secret-examples/`。
2. **清理红线**：容器/网络/卷清理命令必须按名称或标签过滤，严禁无过滤全量删除。
3. **诚实性**：未实际执行不得写「已通过 / 已验证」，结论必须来自真实命令输出。
4. **公共能力唯一实现**：全部 Dockerfile 集中顶层 `docker/`（`Dockerfile.<节点名>`，D24/D28），构建上下文=仓库根；共享库唯一实现放 `common/`（COPY 用仓根路径）；部署期文件留 `solutions/<方案ID>/deploy/`；方案 `FROM` 只能引用 base 或 `image-registry.yaml` 登记的下游制品。
5. **基底实测前不写 FROM**：`ubuntu:26.04` digest 经开工步骤 0 实测锁定 `image-registry.yaml` 后，才允许任何 Dockerfile 引用。
6. **需求先行**：`git tag req-frozen/*` 打上之前不启动实现开发。
7. **配置唯一源 + 随机生成**：每方案一个配置事实源；可随机凭据部署时自动生成落 0600；部署态配置不入库。
8. **平台变量不写死**：镜像地址一律用 GitHub Actions 变量拼装（`github.repository_owner` / `github.repository` 转小写），不把组织名写死进代码。
9. **tag 纪律**：只允许 `stable` 与 `stable-<yyyymmdd>`；先测后推、红不入库；缓存走 `<artifact>-cache:buildkit` 独立引用。**mirror 豁免：stub Dockerfile + crane copy 类镜像同步体系按需求 v2.0.0 白名单放行（只放仓不使用侧，D31）。** **devbox-dsh 特例（需求方 2026-12-27 批准）：tag 仅 `stable` + `stable-dsh-<dsh版本>` 两 tag，无 `stable-<yyyymmdd>` 日期 tag——版本/配置不变不重建，重建由 Dockerfile/配置/dsh 版本变动驱动（skip-check hash；版本权威源=Dockerfile ARG DSH_VERSION）。**
10. **需求与验收基准不可被实现方改写**：`docs/global/**`、`docs/local/**`、`contracts/**`、`AGENTS.md` 只能经需求方确认的需求 PR 变更。
11. **先读需求再动手**：接手任何范围先按 `docs/global/06-镜像体系交接.md` §2 读档顺序读完需求与 nodes/ 清单，有疑问回需求方确认。
12. **部署期文件与构建期文件分离**：部署期文件留 `solutions/<方案ID>/deploy/`；构建期文件只进 `docker/<节点名>/`（D24）。
13. **数据卷口径**：`/work`=用户数据 bind mount（宿主↔容器同路径，默认 pwd 可指定，权限一致）；`/home/dev`=持久数据卷独立；容器内 dev 用户与宿主隔离（D25）。
14. **镜像构建推送只经 GitHub Actions 流水线**：本地/手动 `docker push` 禁止；本地构建仅限测试不入库（D23，push_policy: ci-only）。
15. **二进制资源文件禁入库**：logo/图标/图片/字体/音视频及一切二进制资产不入 git 仓库；白名单暂空，需要时走 release 资产（v2.1.0 T-0.1）。

## 5 需求追溯与文档

1. REQ 编号体系 `REQ-<域码>-<三位序号>`，域码见 `04-文档规范`；提交与 PR 必须标注 REQ 条目。
2. 文档只放 `docs/`；方案目录内不放设计文档（README 入口指引除外）。
3. 过程记录走 Issue / PR，不建 GAP / 询问 / tasks 文档。
4. 需求变更唯一通道 = 需求 PR（升版本 + 写修订历史）→ 需求方 approve 合入 → 才可动实现；实现 PR 不得夹带需求文档改动（CI 检查）。
5. 冻结线以 `git tag req-frozen/<日期>` 为准。

## 6 提交与分支

1. Conventional Commits 中文摘要：`feat|fix|docs|chore|refactor|test(范围): 摘要`。
2. `main` 受保护，只能 PR 合入。
3. 分支名匹配 `^(feat\|fix\|docs\|chore\|refactor\|test)/[a-z0-9][a-z0-9-]{2,40}$`。
4. 一次提交一个主题。

## 7 验收口径

- 一条改动算完成 = 对应 REQ 满足 + BDD 场景绿（首红证据已贴 PR）+ 契约声明覆盖无缺口（implemented 条目）+ CI 全绿 + 双实现一致性比对通过（核心层）。
