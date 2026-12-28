#!/bin/sh
# solutions/gateway/cli.sh —— gateway 方案单一命令行入口（v3 目录规整：core-gw/
# deploy-suite 双入口合并，选型=子命令分发形态 `cli.sh gateway <function> [args...]`）
#
# 分发函数集：
#   gw_render_entries / gw_validate / gw_component_start / gw_component_stop
#     （功能层 = 同目录 gateway.sh）
#   deploy_suite_run（部署编排 = 同目录 deploy.py）
#
# 退出码 = errors.yaml 语义（core_fail 码映射）
set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

if [ $# -lt 2 ] || [ "$1" != "gateway" ]; then
  printf '用法: cli.sh gateway <function> [args...]\n' >&2
  printf '  函数: gw_render_entries gw_validate gw_component_start gw_component_stop deploy_suite_run\n' >&2
  exit 1
fi
func=$2
shift 2

case $func in
  gw_*)
    # shellcheck source=gateway.sh
    . "$here/gateway.sh"
    core_state_ready
    CORE_CALL_START_MS=$(core_now_ms)
    export CORE_CALL_START_MS
    "$func" "$@"
    exit $?
    ;;
  deploy_suite_run)
    exec python3 "$here/deploy.py" "$func" "$@"
    ;;
  *)
    printf '未知函数: %s\n' "$func" >&2
    exit 127
    ;;
esac
