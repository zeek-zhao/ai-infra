# common/volume-init/init.sh —— volume-init 语义层（功能层，shell 权威单实现）
#
# 契约：contracts/volume.yaml（volume@1.0.0，待需求方确认）；错误码 ⊆ contracts/errors.yaml。
# 语义层消费原语层：dk_volume_check / dk_cli（common/docker，其内部复用 common/core），
# 不重复实现（03 §4.1 分层判据）。dash 兼容；stdout 只出计划/行为记录行
# （动作<TAB>源绝对路径<TAB>目标绝对路径）；日志与事件走 stderr。
#
# 修缺陷 #4（dry-run 与实际两套判断）：计划即唯一事实源——vi_plan 与 vi_apply
# 共用 _vi_plan_lines，apply 的行为记录就是计划本身，逐行一致。
# 修缺陷 #5（保留清单 glob 在调用者目录展开、不支持空格路径）：vi_preserve_resolve
# 以目标卷根为展开基准，展开时仅以换行分词（IFS），空格路径原样保留。
#
# 路径约定：不含换行与 TAB（记录行以 TAB 分隔）；glob=shell 通配
# （* 不跨目录、不匹配点开头文件）。

_here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=../docker/docker.sh
. "$_here/../docker/docker.sh"

# ── 保留清单解析（修缺陷 #5）─────────────────────────────────────
vi_preserve_resolve() { # <list_file> <target_root> → stdout: 命中的目标相对路径（逐行）
  local list="${1:-}" root="${2:-}"
  if [ -z "$list" ] || [ -z "$root" ] || [ ! -f "$list" ] || [ ! -d "$root" ]; then
    printf 'vi_preserve_resolve: 保留清单或目标卷根目录不存在（list=%s root=%s）\n' "$list" "$root" >&2
    return 1
  fi
  local oldIFS=$IFS pattern p rel
  # 仅以换行分词：展开结果中的空格不会被拆词（含空格路径支持的关键）
  IFS='
'
  set +f
  while IFS= read -r pattern || [ -n "$pattern" ]; do
    pattern=$(printf '%s' "$pattern" | tr -d '\r')
    case $pattern in
      ''|\#*) continue ;;
    esac
    for p in "$root"/$pattern; do
      [ -e "$p" ] || continue   # 无命中时保留字面量，跳过
      rel=${p#"$root"/}
      printf '%s\n' "$rel"
    done
  done < "$list"
  set -f
  IFS=$oldIFS
  return 0
}

# ── 计划函数（vi_plan 与 vi_apply 共用——修缺陷 #4 的根）─────────
_vi_plan_lines() { # <src> <dst> <preserve_file|-> → stdout: 计划行（按相对路径排序）
  local src=$1 dst=$2 preserve=$3
  if [ "$preserve" != "-" ] && [ ! -f "$preserve" ]; then
    printf 'vi_plan: 保留清单不存在: %s\n' "$preserve" >&2
    return 1
  fi
  local pres_set="" rel action p rc
  if [ "$preserve" != "-" ] && [ -d "$dst" ]; then
    pres_set=$(vi_preserve_resolve "$preserve" "$dst")
    rc=$?
    if [ "$rc" -ne 0 ]; then
      return "$rc"
    fi
  fi
  # 条目粒度=文件；目标不存在视为空目标（计划只读，不创建）
  find "$src" -type f | LC_ALL=C sort | while IFS= read -r p; do
    rel=${p#"$src"/}
    action=copy
    if [ -e "$dst/$rel" ]; then
      if printf '%s\n' "$pres_set" | grep -Fxq -- "$rel"; then
        action=preserve   # 命中保留清单：旧数据保留，种子不覆盖
      elif cmp -s -- "$p" "$dst/$rel"; then
        action=skip       # 目标与种子一致：无需动作
      fi
    fi
    printf '%s\t%s\t%s\n' "$action" "$p" "$dst/$rel"
  done
  return 0
}

# ── vi_plan：只读计划 ────────────────────────────────────────────
vi_plan() { # <source_dir> <target_dir> [--preserve-file F] [--dry-run]
  local src="${1:-}" dst="${2:-}"
  if [ $# -ge 2 ]; then shift 2; fi
  local preserve="-" rc
  while [ $# -gt 0 ]; do
    case $1 in
      --preserve-file) preserve=$2; shift 2 ;;
      --dry-run)       shift ;;   # 计划本身只读，旗标仅为显式声明（无第二套逻辑）
      *)               shift ;;
    esac
  done
  if [ -z "$src" ] || [ -z "$dst" ] || [ ! -d "$src" ]; then
    core_fail CORE-FS-001 "源目录不存在: $src"
    return $?
  fi
  core_emit_event INFO core.volume - "生成计划: $src → $dst"
  _vi_plan_lines "$src" "$dst" "$preserve"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"
  fi
  return 0
}

# ── vi_apply：执行计划并产出行为记录（与计划逐行一致）────────────
vi_apply() { # <source_dir> <target_dir|--volume V> [--solution S] [--preserve-file F] [--take-over] [--yes] [--dry-run]
  local src="${1:-}"
  if [ $# -gt 0 ]; then shift; fi
  local dst="" vol="" want_sol="" take_over=0 yes=0 preserve="-" dry=0
  while [ $# -gt 0 ]; do
    case $1 in
      --volume)        vol=$2; shift 2 ;;
      --solution)      want_sol=$2; shift 2 ;;
      --preserve-file) preserve=$2; shift 2 ;;
      --take-over)     take_over=1; shift ;;
      --yes)           yes=1; shift ;;
      --dry-run)       dry=1; shift ;;
      *)               if [ -z "$dst" ]; then dst=$1; fi; shift ;;
    esac
  done
  if [ -z "$src" ] || [ ! -d "$src" ]; then
    core_fail CORE-FS-001 "源目录不存在: $src"
    return $?
  fi
  local rc dst_probe
  if [ -n "$vol" ]; then
    if [ -z "$want_sol" ]; then
      printf 'vi_apply: 卷模式需要 --solution <方案ID>\n' >&2
      return 1
    fi
    # 卷模式：先过原语层归属闸门（DK-VOL-003/001、CONF-001 逃生门透传）；
    # 闸门自身的 stdout（校验记录）不混入行为记录，仅透传其退出码与 stderr 事件
    local gate_args="--solution $want_sol"
    [ "$take_over" = 1 ] && gate_args="$gate_args --take-over"
    [ "$yes" = 1 ] && gate_args="$gate_args --yes"
    dk_volume_check "$vol" $gate_args >/dev/null
    rc=$?
    if [ "$rc" -ne 0 ]; then
      return "$rc"
    fi
    dst=$(dk_cli volume inspect --format '{{.Mountpoint}}' "$vol")
    rc=$?
    if [ "$rc" -ne 0 ] || [ -z "$dst" ]; then
      core_fail CORE-FS-001 "卷挂载点不可得: $vol"
      return $?
    fi
  fi
  if [ -z "$dst" ]; then
    printf 'vi_apply: 缺少目标（target_dir 或 --volume）\n' >&2
    return 1
  fi
  if [ "$preserve" != "-" ] && [ ! -f "$preserve" ]; then
    printf 'vi_apply: 保留清单不存在: %s\n' "$preserve" >&2
    return 1
  fi
  local plan
  plan=$(_vi_plan_lines "$src" "$dst" "$preserve")
  rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"
  fi
  if [ "$dry" = 1 ]; then
    printf '%s\n' "$plan"
    core_emit_event INFO core.volume - "初始化计划(dry-run): 已生成，未执行"
    return 0
  fi
  if [ ! -d "$dst" ]; then
    fs_ensure_dir "$dst" >/dev/null
    rc=$?
    if [ "$rc" -ne 0 ]; then
      return "$rc"
    fi
  fi
  local action spath dpath n_copy=0 n_preserve=0 n_skip=0
  while IFS="$(printf '\t')" read -r action spath dpath; do
    [ -n "$action" ] || continue
    case $action in
      copy)
        mkdir -p -- "${dpath%/*}"
        cp -a -- "$spath" "$dpath"
        rc=$?
        if [ "$rc" -ne 0 ]; then
          core_fail CORE-FS-001 "卷条目写入失败: $dpath"
          return $?
        fi
        n_copy=$(( n_copy + 1 ))
        ;;
      preserve) n_preserve=$(( n_preserve + 1 )) ;;
      skip)     n_skip=$(( n_skip + 1 )) ;;
      *)        continue ;;
    esac
    # 行为记录行 = 计划行（逐条执行后原样输出，保证与 vi_plan 逐行一致）
    printf '%s\t%s\t%s\n' "$action" "$spath" "$dpath"
  done <<VI_PLAN_EOF
$plan
VI_PLAN_EOF
  core_emit_event INFO core.volume - "初始化完成: copy=$n_copy preserve=$n_preserve skip=$n_skip"
  return 0
}
