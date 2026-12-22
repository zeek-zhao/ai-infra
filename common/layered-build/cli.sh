#!/bin/sh
# common/layered-build/cli.sh —— 分层构建引擎命令行分发器（dash）
# 用法：cli.sh <function> [args...]；退出码 = 函数返回码（errors.yaml 语义）
set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=build.sh
. "$here/build.sh"

core_state_ready
CORE_CALL_START_MS=$(core_now_ms)
export CORE_CALL_START_MS

if [ $# -lt 1 ]; then
  printf '用法: cli.sh <function> [args...]\n' >&2
  exit 1
fi

func=$1
shift

"$func" "$@"
rc=$?
exit "$rc"
