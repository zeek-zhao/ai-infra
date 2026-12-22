# Dockerfile.core ★系统工具层（尽量全，避免下游反复编译）

| 项 | 值 |
|---|---|
| FROM | sources |
| 职责 | 全体系唯一系统包面，一次装全（需求方 2026-12-23：尽量多、尽量全） |
| 体积 | 单 RUN 合层 + --no-install-recommends + 清 man/docs；总量可控 |
| 状态 | 待需求方核对（清单已按批注扩容） |

## 强依赖清单（~45 件，26.04 实测全部可用）
- 基础 16：build-essential、git、curl、wget、openssh-server、sshpass、jq、ripgrep、fzf、tmux、zsh、procps、net-tools、iproute2、rsync、file、unzip、zip、xz-utils、tini、ca-certificates、locales
- 系统增强：less、which、tree、lsof、psmisc、acl、attr、dos2unix、xxd、bash-completion、man-db
- 构建辅助：cmake、pkg-config、libssl-dev、zlib1g-dev、libffi-dev、libncurses-dev
- 网络：iputils-ping、dnsutils、netcat-openbsd、traceroute
- 压缩/备份：bzip2、p7zip-full、lz4、pigz
- 数据库小件：sqlite3

## 不装什么
- 32 位库全剔（lib32z1/lib32stdc++6/libx32z1/libsdl1.2-dev/libzzip-dev）；嵌入式交叉编译全剔
- 调试件→debug 层；监控件→monitor 层；vim→cli 层；python3→python 层
- 26.04 已下线：python2、python3-distutils、libncurses5(-w5)-dev、iptraf
