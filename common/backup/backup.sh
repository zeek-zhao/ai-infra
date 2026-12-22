# common/backup/backup.sh —— 快照与恢复回环（功能层，shell 权威单实现）
#
# 契约：contracts/backup.yaml（backup@1.0.0，待需求方确认）；布局/保留 3/备份仓
# 定义引用 contracts/restore.yaml（唯一真源，不重抄）；错误码 ⊆ errors.yaml
# （CORE-FS-001 复制失败；DEPLOY-BAK-001 坏快照拒绝落位 exit 3）。
# 复用 common/core 设施（事件流 / core_fail / fs_ensure_dir），不重复实现。
# dash 兼容；stdout 只出数据；日志与事件走 stderr。
#
# 快照布局（restore.yaml）： <backup_root>/<方案ID>/<主机短名>/<YYYYMMDD-HHMMSS>/
#   + sha256sums.txt（快照目录内相对路径生成，支持含空格路径）。
# 滚动保留 retention 3（同方案同主机，时间戳字典序=时间序）。
# 恢复回环：sha256 全量校验（坏快照拒绝落位）→ cp -a 落位（0600 与凭据原值
# 不重随机，restore.yaml L4）；sha256sums.txt 为快照元数据不落位。
# BACKUP_STAMP 环境变量仅测试注入时间戳。

_here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=../core/core.sh
. "$_here/../core/core.sh"

BACKUP_RETENTION=${BACKUP_RETENTION:-3}   # 契约登记：restore.yaml retention 3

_backup_stamp() {
  printf '%s' "${BACKUP_STAMP:-$(date +%Y%m%d-%H%M%S)}"
}

bak_create() { # <deploy_root> <solution> --backup-root DIR
  local root="${1:-}" sol="${2:-}"
  if [ $# -ge 2 ]; then shift 2; fi
  local broot=""
  while [ $# -gt 0 ]; do
    case $1 in
      --backup-root) broot=$2; shift 2 ;;
      *)             shift ;;
    esac
  done
  if [ -z "$root" ] || [ -z "$sol" ] || [ -z "$broot" ]; then
    printf 'bak_create: 用法 bak_create <deploy_root> <solution> --backup-root <目录>\n' >&2
    return 1
  fi
  if [ ! -d "$root/$sol" ]; then
    core_fail CORE-FS-001 "部署根方案目录不存在: $root/$sol"
    return $?
  fi
  local host stamp snap rc
  host=$(hostname -s)
  stamp=$(_backup_stamp)
  snap="$broot/$sol/$host/$stamp"
  if [ -e "$snap" ]; then
    core_fail CORE-FS-001 "快照时间戳冲突（已存在）: $snap"
    return $?
  fi
  mkdir -p -- "$snap"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    core_fail CORE-FS-001 "快照目录创建失败: $snap"
    return $?
  fi
  cp -a -- "$root/$sol/." "$snap/"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    core_fail CORE-FS-001 "快照复制失败: $root/$sol → $snap"
    return $?
  fi
  # sha256 清单 + 权限清单：快照目录内相对路径逐行生成（支持含空格路径）。
  # modes.txt 的动机：git 通道只保留可执行位——0600 凭据经推送/克隆后会变 0644，
  # restore 依据 modes.txt 落位后重新收敛权限（restore.yaml L4「0600 与凭据原值」）。
  (cd "$snap" && find . -type f ! -name sha256sums.txt ! -name modes.txt | LC_ALL=C sort \
    | while IFS= read -r f; do sha256sum "$f"; done > "$snap/sha256sums.txt")
  rc=$?
  if [ "$rc" -ne 0 ] || [ ! -f "$snap/sha256sums.txt" ]; then
    core_fail CORE-FS-001 "sha256 清单生成失败: $snap"
    return $?
  fi
  (cd "$snap" && find . -type f ! -name sha256sums.txt ! -name modes.txt -printf '%m %P\n' \
    | LC_ALL=C sort -k 2 > "$snap/modes.txt")
  rc=$?
  if [ "$rc" -ne 0 ] || [ ! -f "$snap/modes.txt" ]; then
    core_fail CORE-FS-001 "权限清单生成失败: $snap"
    return $?
  fi
  # 滚动保留 3（restore.yaml retention）：同方案同主机，删最旧
  local dir="$broot/$sol/$host" list count extra oldest
  list=$(ls -1 "$dir" 2>/dev/null | LC_ALL=C sort)
  count=$(printf '%s\n' "$list" | grep -c . || true)
  extra=$(( count - BACKUP_RETENTION ))
  if [ "$extra" -gt 0 ]; then
    for oldest in $(printf '%s\n' "$list" | head -n "$extra"); do
      rm -rf -- "$dir/$oldest"
      core_emit_event INFO core.backup - "滚动保留: 删除最旧快照 $dir/$oldest"
    done
  fi
  local files
  files=$(find "$snap" -type f ! -name sha256sums.txt ! -name modes.txt | grep -c . || true)
  core_emit_event INFO core.backup - "快照已创建: $snap（files=$files）"
  printf 'snapshot=%s\nfiles=%s\n' "$snap" "$files"
  return 0
}

bak_latest() { # <solution> --backup-root DIR
  local sol="${1:-}"
  if [ $# -ge 1 ]; then shift; fi
  local broot=""
  while [ $# -gt 0 ]; do
    case $1 in
      --backup-root) broot=$2; shift 2 ;;
      *)             shift ;;
    esac
  done
  if [ -z "$sol" ] || [ -z "$broot" ]; then
    printf 'bak_latest: 用法 bak_latest <solution> --backup-root <目录>\n' >&2
    return 1
  fi
  local dir="$broot/$sol/$(hostname -s)" latest
  latest=$(ls -1 "$dir" 2>/dev/null | LC_ALL=C sort | tail -n 1)
  if [ -z "$latest" ]; then
    printf 'bak_latest: 该方案该主机无快照: %s\n' "$dir" >&2
    return 1
  fi
  core_emit_event INFO core.backup - "最新快照: $dir/$latest"
  printf 'latest=%s\n' "$dir/$latest"
  return 0
}

bak_restore() { # <snapshot> <target_dir>
  local snap="${1:-}" target="${2:-}"
  if [ -z "$snap" ] || [ -z "$target" ] || [ ! -d "$snap" ]; then
    core_fail DEPLOY-BAK-001 "快照不可得: $snap（坏快照拒绝落位）"
    return 3   # errors.yaml：DEPLOY-BAK-001 exit 3（统一出口默认映射不含 3，显式返回）
  fi
  if [ ! -f "$snap/sha256sums.txt" ]; then
    core_fail DEPLOY-BAK-001 "快照缺 sha256 清单，拒绝落位: $snap"
    return 3
  fi
  if [ -s "$snap/sha256sums.txt" ]; then
    # 空清单＝空快照（方案目录为空），无条目可校验
    (cd "$snap" && sha256sum -c sha256sums.txt --quiet) >/dev/null 2>&1
    rc=$?
    if [ "$rc" -ne 0 ]; then
      core_fail DEPLOY-BAK-001 "快照 sha256 校验失败，拒绝落位: $snap"
      return 3
    fi
  fi
  fs_ensure_dir "$target" >/dev/null
  rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"
  fi
  cp -a -- "$snap/." "$target/"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    core_fail CORE-FS-001 "快照落位失败: $snap → $target"
    return $?
  fi
  rm -f -- "$target/sha256sums.txt" "$target/modes.txt"
  # 依据 modes.txt 收敛权限（git 通道不保留 0600，落位后按清单重新 chmod）
  if [ -f "$snap/modes.txt" ]; then
    while read -r mode rel; do
      [ -n "$rel" ] || continue
      chmod -- "$mode" "$target/$rel"
    done < "$snap/modes.txt"
  fi
  local files
  files=$(find "$target" -type f | grep -c . || true)
  core_emit_event INFO core.backup - "恢复落位完成: $target（files=$files，凭据原值不重随机）"
  printf 'restored=%s\nfiles=%s\n' "$target" "$files"
  return 0
}
