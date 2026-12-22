> **v2.0.0 导入注记（2026-12-23）**：本文档为 tmp 仓考古存档。下列 Q 项在 ai-infra 阶段 A 需求导入时的决议结果：Q1/Q2 令牌问题——ai-infra 侧 gh token 已更新可用；Q3——ai-infra main 为默认分支；Q4——标签保留不清理（ai-infra 无此负担，旧仓清理归需求方 D14）；Q5——pip --break-system-packages 已在 ai-infra 构建实测通过；Q6——ai-infra 未引入 Dockerfile.test 孤儿文件（test 节点为正式缓存层）；Q7——**已决议：devops 全家桶只 mirror 入库（D1）**；Q8——语义按"历史快照/候选"登记（D14 清理时由需求方定）；Q9——ai-infra 无该脚本引用；Q10——ai-infra 统一使用大写 ENTRYPOINT（devbox-ssh 现役镜像已实测 ENTRYPOINT 覆盖语义）；Q11——**已决议：ai-infra common/layered-build 引擎落地（步骤 9），registry 缓存消费端留部署环境**；Q12——ai-infra 无弱口令资产（凭据一律部署期注入）；Q13——纳入 config/image-registry.yaml digest 登记表（W2 首跑回填）；Q14——月度核查纳入 mirror-sync 附带校验（待实现）。
>
# 04 · 待确认问题清单

| # | 问题 | 现状/证据 | 建议 |
|---|---|---|---|
| Q1 | `gh_token` 已失效（401） | `/home/jenkins/.zeek/.secrets/gh_token` 无法访问 GitHub API | 需求方更新令牌后方可复核 ai-docker 远端仓库状态 |
| Q2 | `cnb_token` 走 API 全部 401（errcode:16），仅 git clone/push 可用 | `api.cnb.cool` Bearer/PRIVATE-TOKEN/token/query 四种方式实测均 401；但 git 通道正常（本目录即经 git push 落盘） | 需要仓库管理 API（如开 PR）时需重新授权令牌 |
| Q3 | `tmp` 空仓首次提交语义 | clone 时提示 `cloned an empty repository`，本目录首提交即建立 `main` 基线 | 确认 `main` 为默认分支且无需分支保护配置 |
| Q4 | 39 个仅存于标签的 Docker 定义是否保留 | 见 01 附录 B；`r-v28rc` 与 main 零差异，`devbox-1.0.0` 为初代快照 | 建议保留标签不清理（git 标签零成本、可考古）；如需删除请需求方列名单 |
| Q5 | 26.04 包可用性 | §03 已实测两轮（apt-cache + 基座运行）；`pip3 --break-system-packages`、OPTIONAL_PACKAGES 逻辑仍待构建期实测 | 在 L2/L3 首次构建时逐项验证并回写 03 文档 §7 |
| Q6 | `docker/Dockerfile.test` 用途 | 8 行，FROM ubuntu:22.04 + ENV，无后续步骤 | 疑似手工调试夹具；确认后删除或移入 tests/fixtures |
| Q7 | devops 全家桶是否纳入新体系 | jenkins/jira/confluence/gerrit/ldap/nexus3 等 15 个纯引用 + 3 个加工镜像；部分 latest/stable 浮动 tag、含弱口令 | 建议仅把 jenkins/jenkins_slave（修弱口令）与 caddy 纳入 L5；纯引用清单升级为 digest 登记表；其余待批 |
| Q8 | `r-v28rc` 与 `devbox-1.0.0` 标签定位 | r-v28rc=main 发布候选（零差异）；devbox-1.0.0=初代 devbox 快照 | 确认是否需要在说明中登记为"历史快照/候选"语义 |
| Q9 | `docker/devops/caddy/README.md` 引用不存在的 `scripts/docker.sh` | README 提及 `caddy_module()`，脚本在本目录不存在 | 确认脚本归属仓或修订 README |
| Q10 | `ai-docker/solutions/devbox-ssh/Dockerfile.app` 末行小写 `entrypoint [...]` | 非 BuildKit 标准指令，疑似注释笔误 | 需求方确认原意（应为注释还是 ENTRYPOINT） |
| Q11 | 分层引擎收敛（cnb layered-build vs ai-docker layered-image-build） | 两引擎功能重叠（内容寻址 tag），后者多 verify/gc/rollback | 建议 cnb 版起步，缺的运维子命令按需移植（03 §5，待批） |
| Q12 | `Dockerfile.jenkins_slave` 弱口令 `123456` | 硬编码在镜像层 | 改部署期随机生成（cnb 纪律 §1/§6），旧镜像视为不安全资产 |
| Q13 | devops 多个上游镜像浮动 tag（jenkinsfile-runner:latest、openldap:stable、nginx:stable、tomcat:11.0 等） | 无法复现构建 | 纳入 digest 登记表后逐步锁版 |
| Q14 | `ubuntu:26.04` digest 滚动 | 登记值解析于 2026-12-19，上游会滚动 | 建议月度核查流程（可纳入 mirror-sync nightly 附带校验） |

## 环境限制备忘

- 本轮产出通道：git push（API 不可用，见 Q2）；`docker/` 仅含文档，不含任何 Dockerfile/代码改动。
- 实测环境：远程主机 docker 26.1.0，锁定 digest 拉取并实跑 apt 查询（2026-12-22）。
