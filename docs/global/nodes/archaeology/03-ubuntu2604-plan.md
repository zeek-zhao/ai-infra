# 03 · Ubuntu 26.04 派生分层规划（L0–L5）

> 原则：不变沉底、易变浮上；全链 ARG 参数化；上游 digest 锁定；tag 纪律 `stable` / `stable-<yyyymmdd>`（对齐 cnb-ai-docker §8/§9 硬约束）。基底取 `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd`（2026-12-19 解析，登记于 cnb-ai-docker `config/image-registry.yaml`；**滚动后再解析更新**）。

## 1. 分层定义

| 序 | 层 | 变更频率 | 内容 | 缓存 key 策略 |
|---|---|---|---|---|
| L0 | `base` | 极低 | 纯底座：`ubuntu:26.04@<digest>`，仅 CA + DEBIAN_FRONTEND | 引用上游 digest，不构建 |
| L1 | `mirror` | 低 | 源配置：APT_MIRROR（USTC/aliyun/tencent 可选）、PIP_INDEX_URL、NPM_REGISTRY、GOPROXY 全 ARG 化；TZ=Asia/Shanghai、LANG=en_US.UTF-8 + locale-gen、deb822 兼容写法（吸取 docker/ubuntu24.04 经验） | 源 ARG 变化才失效 |
| L2 | `sys` | 中低 | 系统 apt：build-essential、git、curl、wget、openssh-server、jq、tmux、zsh、locales、tzdata、procps、net-tools、iproute2、rsync、file、unzip 等（包清单取自 docker/ubuntu24.04/Dockerfile.base 强依赖，按 §7 实测剔除已下线项） | 包清单 hash（继承 cnb layered-lib 内容寻址思路） |
| L3 | `feature-*` | 中 | 一功能一层可组合，均 `ARG FROM 上游层 digest`：<br>`feature-python`（pip 清单 + 版本 ARG，PEP 668 处理显式化）<br>`feature-node`（nvm + NODE_VERSION + 全局包清单）<br>`feature-go`（GO_VERSION）<br>`feature-java`（openjdk-17/21 + Gradle/Maven ARG）<br>`feature-rust`（rustup + 工具链版本）<br>`feature-cli`（omz + 插件 + yq/hadolint/allure 等单二进制）<br>`feature-test`（pytest/allure-pytest/bats）<br>`feature-user`（dev 用户 + skel + user.sh 语义） | 每层独立 key，语言升级不互相重编 |
| L4 | `artifact-lock` | 高 | nightly mirror-sync 制品：tailscale/magpie 二进制 + `mirrors.lock.json` | 由 nightly job 产出 tag |
| L5 | `app/runtime` | 最高 | 业务与配置（gateway/devbox-ssh/devbox-dsh/mcp-gw/devops 套件等），最小依赖、非 root 用户、EXPOSE 收敛 | 业务内容 hash |

## 2. 每层 Dockerfile 骨架（要点式）

```dockerfile
# L1 mirror（示意）
ARG BASE_REF=ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd
FROM ${BASE_REF}
ARG APT_MIRROR=""      # ""=官方源；USTC/aliyun/tencent 显式传入
ARG TZ=Asia/Shanghai
ARG LANG_UTF8=en_US.UTF-8
RUN if [ -n "$APT_MIRROR" ]; then \
      sed -i "s|http://archive.ubuntu.com/ubuntu|${APT_MIRROR}|g; s|http://security.ubuntu.com/ubuntu|${APT_MIRROR}|g" /etc/apt/sources.list 2>/dev/null || true; \
      sed -i "s|http://archive.ubuntu.com/ubuntu|${APT_MIRROR}|g; s|http://security.ubuntu.com/ubuntu|${APT_MIRROR}|g" /etc/apt/sources.list.d/ubuntu.sources 2>/dev/null || true; \
    fi \
 && apt-get update && apt-get install -y --no-install-recommends locales ca-certificates tzdata \
 && ln -fs /usr/share/zoneinfo/${TZ} /etc/localtime && locale-gen ${LANG_UTF8}
ENV TZ=${TZ} LANG=${LANG_UTF8}
```

```dockerfile
# L3 feature-node（示意；其余 feature 同构）
ARG SYS_REF=<L2 内容寻址 ref>
FROM ${SYS_REF}
ARG NODE_VERSION=22
ARG NPM_REGISTRY=https://registry.npmmirror.com
RUN curl -fsSL "https://nodejs.org/dist/latest-v${NODE_VERSION}.x/SHASUMS256.txt" -o /tmp/s \
 && T=$(awk '/linux-x64.tar.xz$/{print $2}' /tmp/s | head -1) \
 && curl -fsSL "https://nodejs.org/dist/latest-v${NODE_VERSION}.x/$T" -o /tmp/n.tar.xz \
 && grep " $T$" /tmp/s | sha256sum -c - && tar -xJf /tmp/n.tar.xz -C /usr/local --strip-components=1 \
 && npm config set --global registry "$NPM_REGISTRY"
```

> 骨架均为**设计稿**，落地前需按 §7 实测清单逐层构建验证；SHASUMS 校验、`--no-install-recommends`、构建后清缓存（`rm -rf /var/lib/apt/lists/*`）为每层硬性要求。

## 3. 阶段成品组合

| 成品 | 组合 | 用途 |
|---|---|---|
| `baseline` | L0+L1 | 源/locale/时区验证的最小可分发底座 |
| `toolchain` | L0..L3（按需语言子集，如 +python+node+go） | 日常开发 |
| `build` | toolchain + 构建器（bazel/gradle/maven，可作 feature-build） | CI 构建 |
| `test` | baseline + feature-test | 测试执行 |
| `runtime` | baseline + 应用最小依赖（L5） | 生产/常驻服务 |

## 4. 命名与 tag 规则

- 镜像名：`<域>/<slug>/ai-docker/<层或成品>`（沿用 cnb `docker.cnb.cool/zeek-zhao/ai-docker/<制品>:<tag>` 通道）。
- 层 tag：`<layer>-<key12>`（内容寻址，12 位 hex，继承 layered-lib 语义）+ 滚动别名 `<layer>`；成品 tag 仅 `stable` / `stable-<yyyymmdd>`；**禁 latest**。
- 缓存：`<制品>-cache:buildkit` 独立引用，不占业务 tag。

## 5. 与 layered-build 引擎的对接

- 层声明建议采用 cnb `solutions/devbox-ssh/layered/layers.yaml` 的四层声明格式扩展为：

```yaml
layers:
  - { name: mirror,   dir: layers/mirror,   from: L0_DIGEST }
  - { name: sys,      dir: layers/sys,      from: layer:mirror }
  - { name: py,       dir: layers/feature-python, from: layer:sys }
  - { name: node,     dir: layers/feature-node,   from: layer:sys }
  # ... 每条目 name/dir/from/from_arg/args/copy_entries
```

- 引擎二选一（待批）：cnb `common/layered-build/layered-lib.sh`（精简、内容寻址 key）或 ai-docker `common/layered-image-build`（完整：verify/gc/rollback/retention）。**推荐 cnb 版起步**，缺失的 gc/retention 以 workflow 补。

## 6. digest 锁定与登记

- 所有上游（L0 基底、feature 内二进制版本、L4 制品）统一登记进 `config/image-registry.yaml` 的 `bases`；`FROM` 一律 digest 形式；上游滚动后重新解析并更新登记（注明解析日期）。

## 7. 26.04（resolute）包可用性实测（2026-12-22，锁定 digest 上 `apt-cache policy` 实跑）

**已下线（Candidate: none）**：
- `python2`、`python3-distutils`、`libncurses5-dev`、`libncursesw5-dev`、`iptraf`、`docker-ce-cli`（官方 apt 仓未在 26.04 提供——需走 docker 官方源，ubuntu 仓 `docker.io` 29.1.3 可用）

**仍可用（实测版本）**：
- `lib32z1` 1.3.x、`lib32stdc++6` 16、`libx32z1` 1.3.x、`libsdl1.2-dev` 1.2.72、`libzzip-dev` 0.13.78、`bsdmainutils` 12.1.8、`checkinstall` 1.6.2、`desktop-file-utils` 0.28、`nmap` 7.98、`socat` 1.8.1、`ethtool` 6.19、`nload`、`bsdiff`、`diffstat`、`multitail` 7.1.5、`silversearcher-ag` 2.2.0、`atop`、`nmon`、`iftop`、`iotop`、`cvs`
- `default-jre(-headless)` 1.25、`openjdk-17-jdk` 17.0.21、`openjdk-21-jdk` 21.0.13
- `python3` 3.14.3（**基座默认无 python3，需显式安装**）、`python3-pip` 25.1.1、`python-is-python3` 3.13.3
- `zsh` 5.9、`tmux` 3.6a、`git` 2.53、`curl` 8.18、`jq` 1.8.1、`ripgrep` 15.1、`fzf` 0.67、`build-essential` 12.12、`bats` 1.13、`caddy` 2.6.2、`tini` 0.19、`supervisor` 4.3、`openssh-server` 10.2p1、`locales`/`tzdata`/`ca-certificates` 正常

**仍需运行期验证（待实测）**：
- `pip3 --break-system-packages` 在 python 3.14 + PEP 668 下的行为（L3 feature-python 落地时验证，建议改为 venv 优先）
- openjdk-17/21 安装后 `update-alternatives` 行为、OPTIONAL_PACKAGES 探测逻辑在新 apt 版本的输出格式
- `ubuntu:26.04` digest 滚动跟踪（建议每月核查 image-registry.yaml）
