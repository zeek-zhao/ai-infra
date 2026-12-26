# common/docker/docker.sh —— docker 原语层（功能层，shell 权威单实现）
#
# 契约：contracts/docker.yaml（docker@1.0.0，待需求方确认）；错误码 ⊆ contracts/errors.yaml。
# 复用核心层设施（事件流 / core_fail 统一出口 / ver_compare），不重复实现（03 §1 验收标准）。
# dash 兼容：无数组 / 无 [[ ]] / 无进程替换 / 无 shopt；stdout 只出数据；日志与事件走 stderr。
#
# 故障注入（仅测试用）：DOCKER_FAULT_NOBIN=1 → 视 docker 不存在；
# DOCKER_FAULT_DAEMON=1 → 视 daemon 不可达；DOCKER_FAULT_VERSION=<ver> → 以注入版本
# 替代 daemon 实测版本（daemon 版本无法降级，DK-DMN-002 路径以此触达；
# 真实路径以宿主 daemon 为对象，测试环境实测 28.4.0）。

DOCKER_MIN=${DOCKER_MIN:-20.10}                    # 契约登记：contracts/docker.yaml settings.docker_min
RM_CONFIRM_THRESHOLD=${RM_CONFIRM_THRESHOLD:-10}   # 契约登记：settings.rm_confirm_threshold

# 收敛 R2：_here=本文件真实目录——source 语境 $0=entrypoint.sh 漂移，探测本文件
# 在位目录（镜像同构 /usr/lib/ai-infra/docker/docker.sh；仓内 common/docker/）
for _d in "$(dirname -- "$0")" /usr/lib/ai-infra/docker; do
  if [ -f "$_d/docker.sh" ] && [ -f "$_d/../core/core.sh" ]; then
    _here=$(CDPATH= cd -- "$_d" && pwd)
    break
  fi
done
# volume-init 归位子目录语境（$_here=common/docker/volume-init）→ 上一级即 docker 根
[ -n "${_here:-}" ] && [ -f "$_here/docker.sh" ] || {
  _p=$(CDPATH= cd -- "$(dirname -- "$0")/.." 2>/dev/null && pwd)
  [ -f "$_p/docker.sh" ] && [ -f "$_p/../core/core.sh" ] && _here=$_p
}
[ -n "${_here:-}" ] || _here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=../core/core.sh
. "$_here/../core/core.sh"

# ── 族：cli —— docker 命令统一包装 ────────────────────────────────
dk_cli() { # <docker 子命令...>（前置检查 + 透传执行 + 事件）
  if [ "${DOCKER_FAULT_NOBIN:-0}" = 1 ] || ! command -v docker >/dev/null 2>&1; then
    core_fail DK-CLI-001 "docker 命令不存在"
    return $?
  fi
  if [ "${DOCKER_FAULT_DAEMON:-0}" = 1 ]; then
    core_fail DK-DMN-001 "docker daemon 不可达"
    return $?
  fi
  local ver rc cmp_out
  if [ -n "${DOCKER_FAULT_VERSION:-}" ]; then
    ver=$DOCKER_FAULT_VERSION
  else
    ver=$(docker version --format '{{.Server.Version}}' 2>/dev/null)
    rc=$?
    if [ "$rc" -ne 0 ] || [ -z "$ver" ]; then
      core_fail DK-DMN-001 "docker daemon 不可达"
      return $?
    fi
  fi
  cmp_out=$(ver_compare "$ver" "$DOCKER_MIN")
  rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"   # daemon 版本格式异常（CORE-VER-001）原样上抛，契约未单独声明
  fi
  if [ "$(printf '%s\n' "$cmp_out" | sed -n 's/^compare=//p')" = "-1" ]; then
    core_fail DK-DMN-002 "docker daemon 版本低于最低要求: $ver < $DOCKER_MIN"
    return $?
  fi
  docker "$@"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    core_fail DK-CLI-002 "docker 命令执行失败: $1（rc=$rc）"
    return $?
  fi
  core_emit_event INFO core.docker - "docker 命令执行成功: $*"
  return 0
}

# ── 族：rm —— 清理闸门 ───────────────────────────────────────────
dk_rm() { # [--name N] [--label K=V]... [--yes]（闸门：过滤校验→命中清单→阈值确认→执行）
  local name="" yes=0 filters="" filter_given=0
  while [ $# -gt 0 ]; do
    case $1 in
      --name)  name=$2; filters="$filters --filter name=$2"; shift 2 ;;
      --label) filter_given=1; filters="$filters --filter label=$2"; shift 2 ;;
      --yes)   yes=1; shift ;;
      *) shift ;;
    esac
  done
  if [ -z "$name" ] && [ "$filter_given" != 1 ]; then
    # 闸门第一步：无过滤删除的能力不存在（DK-RM-001，需求方 2026-12-22 确认登记）
    core_fail DK-RM-001 "清理闸门拒绝：缺少 name=/label= 强制过滤条件，未执行任何删除"
    return $?
  fi
  local ids rc count removed=0 id n
  ids=$(dk_cli ps -aq $filters)
  rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"   # 前置检查码（DK-CLI-001/DK-DMN-001/DK-DMN-002）透传
  fi
  count=$(printf '%s\n' "$ids" | grep -c .)
  # 闸门第二步：执行前打印命中清单（stdout 数据行 hit=<name>）
  for n in $(dk_cli ps -a --format '{{.Names}}' $filters); do
    printf 'hit=%s\n' "$n"
  done
  core_emit_event INFO core.docker - "清理闸门: filters=[${filters# }] 命中=$count"
  # 闸门第三步：命中超阈值须显式 --yes（CONF-001 exit 64）
  if [ "$count" -gt "$RM_CONFIRM_THRESHOLD" ] && [ "$yes" != 1 ]; then
    core_fail CONF-001 "清理命中 $count 条超过阈值 $RM_CONFIRM_THRESHOLD，需显式 --yes 确认"
    return $?
  fi
  # 闸门第四步：执行删除（rm -f，含运行中容器）
  for id in $ids; do
    dk_cli rm -f -- "$id" >/dev/null
    rc=$?
    if [ "$rc" -ne 0 ]; then
      return "$rc"   # DK-CLI-002 透传
    fi
    removed=$(( removed + 1 ))
  done
  core_emit_event INFO core.docker - "清理完成: removed=$removed"
  printf 'removed=%s\n' "$removed"
  return 0
}

# ── 族：volume —— 卷接管保护（两级标签）──────────────────────────
dk_volume_check() { # <volume> [--solution ID] [--take-over] [--yes]
  local vol="${1:-}"
  if [ $# -gt 0 ]; then shift; fi
  local want_sol="" take_over=0 yes=0
  while [ $# -gt 0 ]; do
    case $1 in
      --solution)  want_sol=$2; shift 2 ;;
      --take-over) take_over=1; shift ;;
      --yes)       yes=1; shift ;;
      *) shift ;;
    esac
  done
  if [ -z "$vol" ]; then
    printf 'dk_volume_check: 卷名缺失\n' >&2
    return 1
  fi
  local exists=false managed=false sol="" taken_over=false rc allvols m
  allvols=$(dk_cli volume ls -q)
  rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"   # 前置检查码透传
  fi
  if printf '%s\n' "$allvols" | grep -Fxq -- "$vol"; then
    exists=true
  fi
  if [ "$exists" != true ]; then
    # 不存在＝无可接管物，视为通过（消费方创建卷时落标签）
    core_emit_event INFO core.docker - "卷校验: $vol 不存在（视为通过）"
    printf 'volume=%s\nexists=false\nmanaged=false\nsolution=\ntaken_over=false\n' "$vol"
    return 0
  fi
  m=$(dk_cli volume inspect --format '{{index .Labels "ai-infra.managed"}}' "$vol")
  rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"
  fi
  [ "$m" = "true" ] && managed=true
  sol=$(dk_cli volume inspect --format '{{index .Labels "ai-infra.solution"}}' "$vol")
  rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"
  fi
  # 两级标签判据（03 §4.1）：managed=true 且（未指定期望方案 或 solution 匹配）
  if [ "$managed" = true ] && { [ -z "$want_sol" ] || [ "$sol" = "$want_sol" ]; }; then
    core_emit_event INFO core.docker - "卷校验通过: $vol（solution=$sol）"
    printf 'volume=%s\nexists=true\nmanaged=true\nsolution=%s\ntaken_over=false\n' "$vol" "$sol"
    return 0
  fi
  # 非合规细分（需求方 2026-12-22 确认）：标签缺失=DK-VOL-003、归属不符=DK-VOL-001，均报归属
  if [ "$take_over" = 1 ]; then
    if [ "$yes" != 1 ]; then
      core_fail CONF-001 "接管非合规卷 $vol 需显式 --yes 确认"
      return $?
    fi
    core_emit_event WARN core.docker - "卷接管已确认: $vol owner_solution=${sol:-（未登记）} managed=$managed → 放行（落标签由消费方创建卷时执行）"
    printf 'volume=%s\nexists=true\nmanaged=%s\nsolution=%s\ntaken_over=true\n' "$vol" "$managed" "$sol"
    return 0
  fi
  if [ "$managed" != true ]; then
    core_fail DK-VOL-003 "卷缺少 ai-infra 标签: $vol（owner_solution=${sol:-}）"
    return $?
  fi
  core_fail DK-VOL-001 "卷归属不符（期望 $want_sol）: $vol（owner_solution=$sol）"
  return $?
}
