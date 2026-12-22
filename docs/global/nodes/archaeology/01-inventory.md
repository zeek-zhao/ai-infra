# 01 · 逐文件清单

> 扫描基线：2026-12-22，工作树 main @ `7f5d188`（ai-docker）/ `daa356c`（cnb-ai-docker）；`docker/` 为非 git 本地目录。
> 统计口径：`Dockerfile*` 与 `*.Dockerfile` 视为"镜像定义"；`compose*.y*ml`/`docker-compose*.y*ml` 视为"编排"；`.dockerignore` 计入；`.git` 排除。

## 1. 总量

| 来源 | 文件总数 | 镜像定义 | 编排 | .dockerignore | 说明 |
|---|---|---|---|---|---|
| `ai-docker/`（main） | 567 | 18 | 7 | 4 | GitHub 仓，14 个 tag |
| `cnb-ai-docker/`（main） | 217 | 10 | 3 | 0 | CNB 仓 |
| `docker/` | 45 | 40 | 0 | 0 | 非 git 本地目录 |
| 压缩归档 | — | 0 | — | — | 全树无 tar/zip/tgz/gz |

**"归档"的真实形态**：`ai-docker` 的 12 个 `archive/*` 标签（git 标签，非压缩包）+ `devbox-1.0.0`、`r-v28rc` 两个版本标签。

---

## 2. `ai-docker/` main 清单（18 个镜像定义 + 7 编排 + 4 dockerignore）

### 2.1 镜像定义

| 路径 | FROM 链 | 一句话用途 |
|---|---|---|
| `common/deploy/Dockerfile.suite`（66 行） | `ubuntu:24.04` → apt aliyun 源 + docker-ce 仓 | deploy-suite 一体化安装器镜像：打包装机脚本 + 五方案 deploy/ + magpie 源，ENTRYPOINT tini+install.sh |
| `solutions/devbox-ssh/Dockerfile.app`（29 行） | `ARG BASE_LAYER_TAG`（v20 base 层 digest） | devbox-ssh 应用薄壳：清基座遗留脚本 → COPY config/entrypoint/lib/tools/tests。⚠️ 末行 `entrypoint [...]` 小写非标准指令（疑似笔误，见 04 文档） |
| `solutions/devbox-dsh/dockerfiles/Dockerfile.tools`（32 行） | `ARG SSH_REF`（devbox-ssh:ssh digest） | Chromium + playwright-core 烘焙（`/opt/e2e`，NPM_REGISTRY 参数化），构建期 headless 冒烟 |
| `solutions/devbox-dsh/dockerfiles/Dockerfile.dsh`（121 行） | builder `node:<ver>-bookworm-slim` → final `ARG TOOLS_REF` | DSH 应用层：npm 解析 @deepseek-ai/dsh → pnpm 安装 → 并入 nvm node → 覆盖 settings/entrypoint.d/Caddyfile；EXPOSE 22/8080/10000/10001 |
| `solutions/devbox-gw/dockerfiles/Dockerfile.gw`（69 行） | `ARG SSH_IMAGE_REF` | Tailscale 1.106.4 sidecar 网关：ts-entrypoint + supervisor + gw-{render,reload,caddy,certgen}.sh |
| `solutions/magpie-gw/dockerfiles/Dockerfile.plugins`（35 行） | builder `node:22-bookworm-slim` → `FROM scratch AS plugins` | 插件清单种子：`gen-magpie-plugin-list.sh --strict` + npm 安装，输出到 `/opt/mcp/plugins` |
| `solutions/magpie-gw/dockerfiles/Dockerfile.final`（36 行） | `ARG UPSTREAM_REF`（官方 magpie digest） | 官方 magpie + 插件烘焙（构建期 `magpie plugin add`，fail-soft）+ VOLUME /config |
| `solutions/magpie-gw/magpie/Dockerfile`（74 行） | 同上双阶段（plugins-build + final） | magpie 自研镜像单文件版，tag 规则 `<官方版本>-<YYYYMMDD-HHMM>`（CI mirror-sync nightly 构建） |
| `solutions/mcp-gw/Dockerfile`（121 行） | `ubuntu:24.04` 多阶段 base→runtime→sites→final | mcp-gw 单文件版：Caddy + supergateway + 四站（gerrit/atlassian/github/jenkins），github 二进制 SHA256 校验，USER 10001 |
| `solutions/mcp-gw/dockerfiles/Dockerfile.base`（18 行） | `ubuntu:${UBUNTU_TAG:-24.04}` | 分层版 base：tini/curl/jq/supervisor/caddy/python3 + `mcp(10001)` 用户 |
| `solutions/mcp-gw/dockerfiles/Dockerfile.runtime`（20 行） | `ARG BASE_REF` | Node 22.24.0 + supergateway（npmmirror 可选） |
| `solutions/mcp-gw/dockerfiles/Dockerfile.gerrit`（17 行） | `ARG RUNTIME_REF` | 独立 venv：gerrit-mcp-server 1.0.8 + mcp 1.30.0 |
| `solutions/mcp-gw/dockerfiles/Dockerfile.atlassian`（16 行） | `ARG RUNTIME_REF` | 独立 venv：mcp-atlassian 0.23.1 |
| `solutions/mcp-gw/dockerfiles/Dockerfile.github`（19 行） | `ARG RUNTIME_REF` | 官方 github-mcp-server v2.1.0 二进制 + SHA256 校验 |
| `solutions/mcp-gw/dockerfiles/Dockerfile.jenkins`（14 行） | `ARG RUNTIME_REF` | node_modules：jenkins-mcp-server 1.0.3 |
| `solutions/mcp-gw/dockerfiles/Dockerfile.final`（27 行） | `ARG RUNTIME_REF` | 聚合四站（引擎 extra_from 导出 `plugins/<站>/`）+ tools + entrypoint，USER 10001 |
| `common/layered-image-build/tests/fixtures/.../Dockerfile`（3 行） | `ARG CORE_REF` | **测试夹具**：分层引擎自测用 |
| `common/layered-image-build/tests/fixtures/.../Dockerfile.core`（2 行） | `ubuntu:22.04` | **测试夹具** |

### 2.2 编排与忽略文件

| 路径 | 行数 | 用途 |
|---|---|---|
| `solutions/devbox-ssh/docker-compose.yml` | 31 | devbox-ssh 单容器编排 |
| `solutions/devbox-gw/docker-compose.yml` | 36 | TS sidecar：`network_mode: container:<UPSTREAM_CONTAINER>`（强制显式指定） |
| `solutions/devbox-dsh/docker-compose.yml` | 149 | 三服务：devbox-gw（TS）+ devbox（共享 TS 网络栈）+ ts-cleanup（profile） |
| `solutions/magpie-gw/docker-compose.yml` | 135 | 三服务：magpie-ts + magpie + caddy（同 netns），固定容器名（整机唯一栈契约） |
| `solutions/mcp-gw/docker-compose.yml` | 21 | mcp-gw 单服务，`MCP_GW_IMAGE` 必须显式指定 |
| `develop/devbox/workbuddy/compose.workbuddy.yml` | 35 | WorkBuddy 部署叠加（W1 挂载收敛：强制显式 WB_HOST_BROWSE_DIR） |
| `develop/devbox/workbuddy/compose.workspace.yml` | 21 | 可选 /workspace 读写挂载叠加（N2 空值卷拆分） |
| `.dockerignore`（根 17 行；devbox-dsh 25、devbox-ssh 25、magpie-gw 6 行） | — | 控制构建上下文 |

### 2.3 层声明（layers.yaml）

| 路径 | 链 |
|---|---|
| `solutions/devbox-ssh/layered/config/layers.yaml` | `[app]`，冻结 v20 base 层 digest `sha256:0f460c97…` |
| `solutions/devbox-dsh/layered/config/layers.yaml` | `tools → dsh`（tools FROM devbox:ssh digest） |
| `solutions/devbox-gw/layered/config/layers.yaml` | gw 层 |
| `solutions/magpie-gw/layered/config/layers.yaml` | magpie 层 |
| `solutions/mcp-gw/layered/config/layers.yaml` | `base → runtime → {gerrit,atlassian,github,jenkins} → final`（extra_from 聚合） |

---

## 3. `cnb-ai-docker/` main 清单（10 个镜像定义 + 3 编排）

| 路径 | 行数 | FROM | 用途 |
|---|---|---|---|
| `solutions/devbox-ssh/layers/core/Dockerfile` | 13 | `ubuntu:26.04@sha256:a8417def…`（ARG 可覆写） | **系统基座**：ca-cert/curl/git/zsh/tmux/ssh/python3/jq 等；APT_MIRROR ARG |
| `solutions/devbox-ssh/layers/toolchain/Dockerfile` | 19 | `devbox-ssh/core:build` | node（SHASUMS 校验）+ pnpm + Go 1.23；NPM_REGISTRY/NODE_VERSION/GO_VERSION ARG |
| `solutions/devbox-ssh/layers/base/Dockerfile` | 18 | `devbox-ssh/toolchain:build` | dev 用户（PUID/PGID）+ sudo + pip/npm 镜像源配置；版本自检 |
| `solutions/devbox-ssh/layers/ssh/Dockerfile` | 7 | `devbox-ssh/base:build` | 对外基座薄壳：entrypoint + tools；EXPOSE 3000/7681/8081/8082/22 |
| `solutions/devbox-ssh/Dockerfile` | 4 | `ARG FINAL_BASE` | CI 直构最终镜像的薄壳 |
| `solutions/gateway/Dockerfile` | 66 | `ubuntu@sha256:a8417def…` × 2 阶段 | 公共网关：builder 预下载 xray v26.11.9 / cloudflared 2026.12.2 / tailscale 1.106.6 → final Caddy + bats；EXPOSE 8443/10000/10001 |
| `solutions/magpie-gw/Dockerfile` | 44 | `ghcr.io/yetone/magpie@sha256:53480f94…`（**唯一非 ubuntu 基底例外**） | 上游 magpie + 默认副本烘焙（MAGPIE_PREFIX）+ volume-init；USER nonroot(65532) |
| `solutions/mcp-gw/Dockerfile` | 80 | `ubuntu:26.04@sha256:a8417def…` 多阶段 | 四站聚合（apt cache mount + Caddy 官方仓 + supergateway 2.7.0 + PyYAML 6.0.2 + github SHA256 校验），EXPOSE 8888 |
| `solutions/devbox-dsh/Dockerfile` | 9 | `ARG BASE_IMAGE=alpine:3.20`（M1 骨架；M2 起锁 devbox-ssh 基座 digest） | entrypoint 薄壳 |
| `deploy-kit/Dockerfile` | 34 | `docker:27-cli`（apk aliyun 源 + 官方回落） | 部署套件：docker.sock 拉起业务容器 + 问卷/网关 CLI/自检，ENTRYPOINT deploy-kit |

配套编排：`solutions/gateway/deploy/compose.gateway.yaml`（33 行）、`solutions/magpie-gw/deploy/compose.yaml`（37 行）、`solutions/mcp-gw/deploy/compose.yaml`（21 行）。

关键登记：`config/image-registry.yaml`（bases：ubuntu 26.04 digest、magpie-upstream digest、xray/cloudflared/tailscale 版本；artifacts 六制品 + workflow 映射；tag 通道 `stable`/`stable-<yyyymmdd>`；retain 3 / snapshot 5）；`solutions/devbox-ssh/layered/layers.yaml`（core→toolchain→base→ssh 四层声明）。

---

## 4. `docker/` 本地目录清单（40 个镜像定义）

### 4.1 `ubuntu24.04/`（10 个 + user.sh + dev-local.sh；`ubuntu22/` 为前代同构）

| 文件 | 行数 | FROM | 用途 |
|---|---|---|---|
| `Dockerfile.base` | 135 | `ARG UBUNTU_BASE_IMAGE=ubuntu:24.04` | 底座：USTC 源（deb822 兼容）→ locale/TZ → 编译链 → openjdk 17/21 → 嵌入式/32 位库 → `OPTIONAL_PACKAGES` 探测式可选包 → pip（TUNA + `--break-system-packages`）→ `python→python3` 软链 |
| `Dockerfile.tool` | 188 | `ARG BASE_IMAGE=ubuntu24_base:latest` | oh-my-zsh + 插件、repo、Go 1.22.5、yq、hadolint、allure、Node 24（nvm）、git 配置、SSH |
| `Dockerfile.dev` | 118 | `ubuntu24_tool:latest` | docker-ce-cli + compose + Bazel 7.4.1 + Gradle 8.9 + Maven 3.9.11（三级回退）+ `/etc/skel` + `user.sh` ENTRYPOINT（EXPOSE 22 / CMD sshd） |
| `Dockerfile.cpp` | 39 | `ubuntu24_tool:latest` | Bazel + gflags/glog/gtest/boost/opencv + gdb/valgrind/cppcheck/clang |
| `Dockerfile.go` | 12 | `ubuntu24_tool:latest` | skel 薄壳（LABEL 引用未定义 `${GO_VERSION}`，瑕疵） |
| `Dockerfile.python` | 51 | `ubuntu24_tool:latest` | ruff/mypy/ipython 等 + TensorFlow 2.15.0 全家桶 + poetry |
| `Dockerfile.java` | 75 | `ubuntu24_tool:latest` | Gradle + Maven + 阿里云镜像（LABEL 仍写"Ubuntu 22.04"，复制遗留） |
| `Dockerfile.rust` | 77 | `ubuntu24_tool:latest` | rustup（USTC 镜像 + `USE_CN_MIRROR` 开关）+ cargo 多源 config |
| `Dockerfile.hexo` | 56 | `ubuntu24_tool:latest` | 24 个 hexo 全局包 + live2d，ssh 入口 |
| `Dockerfile.fullstack` | 41 | `ubuntu24_tool:latest` | quasar/vue/react CLI + mysql/pg/redis client |
| `user.sh` | — | — | `create_user`/`start_service` 函数式入口，日志 `/var/log/boot_log.log` |
| `dev-local.sh` | — | — | 本地起 `ubuntu24_dev:latest`（IMAGE_NAME 可覆盖，挂 `${HOME}/work`）；**仅 24.04 有** |

### 4.2 `ubuntu22/`（10 个 + user.sh）

与 24.04 同名同构的前代：`base` 全部强依赖（无 OPTIONAL_PACKAGES 探测）、传统 sources.list；`tool/dev` 插件与版本略旧；语言子集 6 个文件与 24.04 **仅 `ARG BASE_IMAGE` 两行差异**（`diff -rq` 全部 10 个 Dockerfile 均不同，但语言子集实质差异仅此）。

### 4.3 `devops/`（18 个 + caddy 3 件）

| 文件 | FROM | 用途 |
|---|---|---|
| `Dockerfile.jenkins` | 105 行 | `jenkins/jenkins:lts-jdk21` → root 换 TUNA bookworm deb822 源 + 常用工具 → jenkins 用户 → 6 组 `jenkins-plugin-cli` 插件（配置即代码/SCM/构建/测试质量/发布/看板）→ 跳过向导 |
| `Dockerfile.jenkinsfile` | 21 行 | `jenkins/jenkinsfile-runner:latest`（**浮动 latest**）+ USTC 源 + 工具 |
| `Dockerfile.jenkins_slave` | 16 行 | `ARG BASE_IMAGE=ubuntu22_tool:latest` → jenkins 用户 uid 2000 + sudo + **硬编码弱口令 `123456`**（安全风险，见 04 文档） |
| 15 个单行文件（cgit/confluence/dnsmasq/gerrit/gitweb/homepage/jira/ldap/ldapadmin/mysql/nexus3/nginx/opengrok/portainer/tomcat） | 各 1 行 `FROM <上游镜像>` | 纯引用拉取清单（无任何加工），版本混合 digest/固定 tag/浮动 tag |
| `caddy/Dockerfile` | 11 行 | `caddy:2.10.0` + apk socat + entrypoint.sh（Gerrit SSH 29418 端口转发后 exec caddy） |
| `caddy/entrypoint.sh` | — | socat fork 转发 + caddy 启动 |
| `caddy/README.md` | — | 引用不存在的 `scripts/docker.sh` 的 `caddy_module()`（不一致，见 04 文档） |

### 4.4 测试夹具

| 文件 | 内容 |
|---|---|
| `Dockerfile.test`（8 行） | `FROM ubuntu:22.04` + LC_ALL/TZ/LANG ENV，无后续步骤 —— 疑似"源配置最小复现"夹具，用途待确认（04 文档） |

---

## 附录 A · `ai-docker` 14 个标签总表

标签时间（`git log -1 --format=%cs`）、docker 定义路径（含 compose/dockerignore，联合 71 路径）与 main 对照：

| 标签 | 指向 | 日期 | docker 路径 | 与 main 相同 | 与 main 不同 | 仅存在于标签 |
|---|---|---|---|---|---|---|
| `archive/devbox-ssh-acceptance` | 9db09be | 2026-12-12 | 22 | 6 | 5 | 11 |
| `archive/feat/devbox-dsh-app` | 3df8015 | 2026-12-11 | 22 | 5 | 5 | 12 |
| `archive/feat/devbox-ssh-v21` | c0a6fd0 | 2026-12-13 | 26 | 7 | 5 | 14 |
| `archive/feat/devbox-v20` | b4c2364 | 2026-12-11 | 20 | 5 | 5 | 10 |
| `archive/feat/dvbox-ssh-scaffold` | bb7c55d | 2026-12-11 | 27 | 2 | 6 | 19 |
| `archive/feat/magpie-gw` | 46fb8f0 | 2026-12-11 | 27 | 2 | 6 | 19 |
| `archive/feat/mcp-gw` | f4dcbcc | 2026-12-13 | 25 | — | — | — |
| `archive/feat/mcp-suite` | 5e27e43 | 2026-12-12 | 30 | — | — | — |
| `archive/feat/v20-dsh-fullstack` | ba10cea | 2026-12-12 | 23 | — | — | — |
| `archive/feat/v20-e5-pick` | dc732d6 | 2026-12-12 | 23 | — | — | — |
| `archive/feat/v20-ssh-rebuild` | c492017 | 2026-12-11 | 22 | — | — | — |
| `archive/refactor/ts-magpie-arch` | f4a12e2 | 2026-12-10 | 22 | — | — | — |
| `devbox-1.0.0` | 3b0b442 | 2026-11-29 | 6 | 0 | 0 | 6 |
| `r-v28rc` | 806c2fd | 2026-12-18 | 29 | 29 | 0 | **0（与 main 完全一致）** |

注：`mcp-gw`/`mcp-suite`/`v20-*`/`ts-magpie-arch` 各标签的 only 计数因扫描中部结果被截断未逐一列出，仅路径归属见附录 B；`r-v28rc` 与 main 零差异（29/29 相同），可视为 main 的发布候选快照。

## 附录 B · 仅存在于标签、main 上已消失的 docker 定义路径

联合去重后 **约 40 个路径**（按主题分组）：

- **devbox 初代（v1.0.0 / ts-magpie-arch）**：`solutions/devbox/{Dockerfile,docker-compose.yml,.dockerignore,dockerfiles/Dockerfile.app}`、`solutions/devbox/layered/dockerfiles/Dockerfile.{base,config,dsh}`（从 644 行单文件抽取的分层版）、`solutions/devbox/magpie/Dockerfile`、`develop/devbox/local/compose.local.yml`
- **devbox-ssh 分层前代（v20 / acceptance）**：`solutions/devbox-ssh/dockerfiles/Dockerfile{,.base,.core,.toolchain}`、`solutions/devbox-stack/Dockerfile`
- **devbox-ssh-v21 独立方案**：`solutions/devbox-ssh-v21/{Dockerfile.app,docker-compose.yml,.dockerignore}`
- **dvbox-ssh / dvbox-ts（早期命名）**：`solutions/dvbox-ssh/{dockerfiles/Dockerfile{,.base,.core,.toolchain},docker-compose.yml,.dockerignore}`、`solutions/dvbox-ts/{dockerfiles/Dockerfile.ts,docker-compose.yml}`
- **devbox-ts**：`solutions/devbox-ts/{dockerfiles/Dockerfile.ts,docker-compose.yml}`
- **mcp-suite（mcp-gw 前身）**：`solutions/mcp-suite/dockerfiles/Dockerfile.{base,runtime,gerrit,atlassian,github,jenkins,final}` + `docker-compose.yml`
- **magpie-gw 旧件**：`solutions/magpie-gw/gw/Dockerfile`（gw 一体镜像，v20-P3 下线）、`solutions/magpie-gw/deploy-kit/Dockerfile`
- **repo-mirror-sync（仅 devbox-1.0.0）**：`solutions/repo-mirror-sync/docker/{toolchain,block,fused}.Dockerfile`（L0 工具链/块镜像/融合视图 OverlayFS 方案，声明式但标注"实测后填 digest"）
- **旧引擎夹具**：`solutions/layered-image-build/tests/fixtures/...`（引擎移至 common/ 前的位置）

## 附录 C · 构建编排与 CI（标注"构建编排"）

| 位置 | 文件 | 触发 | 内容 |
|---|---|---|---|
| ai-docker | `.github/workflows/devbox-ssh-build.yml`（90 行） | push/PR paths + dispatch | 分层链构建 |
| ai-docker | `.github/workflows/devbox-dsh-build.yml`（81） | 同上 | tools→dsh 链 |
| ai-docker | `.github/workflows/devbox-gw-build.yml`（81） | 同上 | gw 层 |
| ai-docker | `.github/workflows/magpie-gw-build.yml`（145） | 同上 | magpie Dockerfile + CI 报告 artifact |
| ai-docker | `.github/workflows/mcp-gw-build.yml`（79） | `solutions/mcp-gw/**` + 引擎 | 分层构建 |
| ai-docker | `.github/workflows/deploy-suite-build.yml`（159） | push/PR + **cron `23 2 * * 1` 周巡** | suite 镜像，tag 矩阵（PR=ci；main=kit+日期） |
| ai-docker | `.github/workflows/mirror-sync.yml`（432） | **cron `20 2 * * *` nightly** | crane copy tailscale/magpie 上游 → `mirrors.lock.json` 回写 + magpie 自研镜像构建 |
| ai-docker | `common/layered-image-build/scripts/` | — | build-layer / hash / verify / pull-layer / gc-tags / rollback / tag-retention / wait-digest + lib.sh |
| ai-docker | 各方案 `scripts/build.sh`、`deploy-up.sh`、`tools/build/update-base-image.sh`、`develop/devbox/workbuddy/scripts/build-workbuddy.sh`、`common/build-lib.sh` | — | 本地构建/部署薄壳 |
| cnb-ai-docker | `.cnb.yml` + `.cnb/workflows/{gateway,deploy-kit,devbox-ssh,devbox-dsh,magpie-gw,mcp-gw}.yml` | `ifModify` 过滤；PR 先跑提交人身份校验 | 每制品：测试（scripts/ci-test.sh）→ buildx（registry cache `<制品>-cache:buildkit`，mode=max）→ 冒烟 → 推 stable/stable-<日期> |
| cnb-ai-docker | `solutions/gateway/tools/build/build.sh`、`scripts/ci/ci-contract.bats`、`scripts/{check-author,ci-test}.sh` | — | 本地构建与契约测试 |

## 附录 D · 夹具与归档声明

- **测试夹具**（不参与任何真实镜像）：`ai-docker/common/layered-image-build/tests/fixtures/repo/solutions/sol-x/dockerfiles/{Dockerfile,Dockerfile.core}`；`docker/Dockerfile.test` 归属存疑（见 04 文档）。
- **归档声明**：全树压缩归档数为 0；"历史/归档"完全由 git 标签承载（附录 A/B）。
