#!/bin/sh
# docker/magpie-gw/install.sh —— magpie 官方二进制安装器（GitHub release 下载 + SHA256SUMS 校验）
#
# B2 关闭落位（docs/global/05-镜像体系需求.md §7.6）：PyPI "magpie" 名被同名无关包占用
# （B4 错包，已移除），安装走 yetone/magpie 官方 release 二进制；SHA256SUMS 校验
# 防源头替换，校验不过即拒装（sha256sum -c 非零退出，set -e 中断）。
#
# 用法: install.sh <version> <install_dir>
#   version     release tag（如 v0.1.7425；Dockerfile ARG MAGPIE_VERSION 传入）
#   install_dir 落位目录（默认 /usr/local/bin；落位名固定 magpie）
# 环境变量:
#   MAGPIE_ASSET     release 资产名（默认 magpie-cli-linux-amd64——容器无桌面运行时选型：
#                    GUI 件 magpie-linux-amd64 需 webkit2gtk 221 包且容器内无显示服务；
#                    CLI 件 --version 零依赖可执行，web/tui 含 gateway 服务模式。
#                    若 W9 实测确需 GUI 形态改此默认/ARG 一行切换）
#   MAGPIE_URL_BASE  下载前缀（默认 GitHub releases download；BDD 篡改/正夹具经 file:// 注入，
#                    被测实现与本镜像构建完全同一脚本）
set -eu

VER=${1:?用法: install.sh <version> <install_dir>}
DEST=${2:-/usr/local/bin}
ASSET=${MAGPIE_ASSET:-magpie-cli-linux-amd64}
BASE=${MAGPIE_URL_BASE:-https://github.com/yetone/magpie/releases/download}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM

curl -fsSL --retry 3 -o "$WORK/$ASSET" "$BASE/$VER/$ASSET"
curl -fsSL --retry 3 -o "$WORK/SHA256SUMS" "$BASE/$VER/SHA256SUMS"
cd "$WORK"
# 精确锚定单行（同名前缀的 .zst 增量件不误入）；两空格+行尾锚定
grep -E "  ${ASSET}\$" SHA256SUMS | sha256sum -c -
mkdir -p -- "$DEST"
install -m 0755 "$ASSET" "$DEST/magpie"
printf 'installed: %s/magpie (%s, %s)\n' "$DEST" "$VER" "$ASSET"
