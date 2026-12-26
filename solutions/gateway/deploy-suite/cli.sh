#!/bin/sh
# solutions/gateway/deploy-suite/cli.sh —— deploy 部署套件入口（python 编排 + shell 启动器）
# 用法：cli.sh deploy_suite_run [args...]；退出码 = errors.yaml 语义
set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec python3 "$here/deploy.py" "$@"
