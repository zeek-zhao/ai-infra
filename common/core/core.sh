# common/core/core.sh —— 核心层 shell 实现（dash 兼容）
#
# 契约：contracts/core.yaml（core@1.0.0）；错误码：contracts/errors.yaml。
# 规则（违反即返工）：
#   - dash 兼容：无数组 / 无 [[ ]] / 无进程替换 / 无 shopt；支持 local。
#   - stdout 只出数据（KEY=VALUE）；--json 时输出统一信封（envelope）。
#   - 日志与事件走 stderr 与事件流文件（$CORE_STATE_DIR/events.log，日志与报告共用同一事件流）。
#   - 凭据类字段（token/key/secret/password，大小写不敏感）自动打码为 ***。
#   - 一切失败经 core_fail 带 errors.yaml 语义码；退出码映射与 errors.yaml 同步。
#   - fs 写入内容一律经 stdin，不进 argv。
#
# 状态协议（sh/py 双实现共用，文件格式一致）：
#   $CORE_STATE_DIR/events.log     事件流（每行一条事件）
#   $CORE_STATE_DIR/trace          当前 trace 标识（单行）
#   $CORE_STATE_DIR/captures.tsv   进行中的捕获：<item_id> <from>
#   $CORE_STATE_DIR/ranges.tsv     已完成的捕获：<item_id> <from> <to>
#   $CORE_STATE_DIR/report.env     报告头（kind/solution/host）
#   $CORE_STATE_DIR/report.summary 报告汇总（total/pass/fail/skip/verdict）
#   $CORE_STATE_DIR/report.items/  检查项（NNNN 顺序编号，逐行 KEY=VALUE）
#   $CORE_STATE_DIR/parsed/        report.yaml 回读结果（header.env + items/NNNN）
#
# 故障注入（仅测试用，sh/py 同协议）：CORE_FAULT_CHMOD=1 → chmod 路径按失败处理；
# CORE_FAULT_RENAME_EXDEV=1 → rename 按跨文件系统失败处理；
# CORE_FAULT_URANDOM=1 → /dev/urandom 按不可用处理。

CORE_STATE_DIR=${CORE_STATE_DIR:-${TMPDIR:-/tmp}/ai-infra-core}
CORE_CONTRACT_VERSION="core@1.0.0"

# ── 基础设施 ──────────────────────────────────────────────────────
core_now_iso() { date +%Y-%m-%dT%H:%M:%S%:z; }
core_now_ms()  { date +%s%3N; }
core_rand4()   { od -An -N2 -tx1 /dev/urandom | tr -d ' \n' | cut -c1-4; }

core_state_ready() {
  mkdir -p -- "$CORE_STATE_DIR" || return 1
  [ -e "$CORE_STATE_DIR/events.log" ]   || : > "$CORE_STATE_DIR/events.log"
  [ -e "$CORE_STATE_DIR/captures.tsv" ] || : > "$CORE_STATE_DIR/captures.tsv"
  [ -e "$CORE_STATE_DIR/ranges.tsv" ]   || : > "$CORE_STATE_DIR/ranges.tsv"
  return 0
}

core_exit_of_code() {
  # 与 contracts/errors.yaml 各码 exit 同步（本层码多为 1；CONF-001=64、CORE-LOCK-001=6、DEPLOY-USR-001=130）
  case $1 in
    CONF-001)       printf '64' ;;
    CORE-LOCK-001)  printf '6' ;;
    DEPLOY-USR-001) printf '130' ;;
    *)              printf '1' ;;
  esac
}

core_source_of_code() {
  case $1 in
    CORE-EVT-*)  printf 'core.evt' ;;
    CORE-REP-*)  printf 'core.report' ;;
    CORE-FS-*)   printf 'core.fs' ;;
    CORE-AUTH-*) printf 'core.auth' ;;
    CORE-UTIL-*) printf 'core.util' ;;
    CORE-TIME-*) printf 'core.time' ;;
    CORE-VER-*)  printf 'core.version' ;;
    CORE-LOCK-*) printf 'core.lock' ;;
    CORE-ENV-*)  printf 'core.env' ;;
    CORE-NET-*)  printf 'core.net' ;;
    CONF-*)      printf 'core.confirm' ;;
    DK-*)        printf 'core.docker' ;;
    DEPLOY-*)    printf 'deploy.preflight' ;;
    *)           printf 'core' ;;
  esac
}

core_json_escape() {
  # 单行值转义：\ → \\ ，" → \" ；换行/制表按协议不出现（值单行）
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr -d '\n\r'
}

core_envelope() { # <ok 1|0> <code> <data_json> <source> [errors_json]
  local okflag=$1 code=$2 data_json=$3 source=$4 errors_json=${5:-[]}
  local ts dur ok_json=false
  ts=$(core_now_iso)
  dur=$(( $(core_now_ms) - ${CORE_CALL_START_MS:-0} ))
  [ "$dur" -ge 0 ] || dur=0
  [ "$okflag" = 1 ] && ok_json=true
  printf '{"ok":%s,"code":"%s","data":%s,"errors":%s,"warnings":[],"meta":{"ts":"%s","source":"%s","duration_ms":%s,"contract":"%s"}}\n' \
    "$ok_json" "$code" "$data_json" "$errors_json" "$(core_json_escape "$ts")" "$(core_json_escape "$source")" "$dur" "$CORE_CONTRACT_VERSION"
}

core_emit_event() { # <level> <source> <code|-> <msg> [fields 带前导空格]
  local level=$1 source=$2 code=$3 msg=$4 fields=${5:-}
  local ts trace
  ts=$(core_now_iso)
  trace=$(cat "$CORE_STATE_DIR/trace" 2>/dev/null || printf '-')
  printf 'ts=%s level=%s source=%s trace=%s code=%s msg="%s"%s\n' \
    "$ts" "$level" "$source" "$trace" "${code:--}" "$msg" "$fields" \
    | tee -a "$CORE_STATE_DIR/events.log" >&2
}

core_fail() { # <code> <msg...>  —— 失败统一出口（REQ-FLOW-011）
  local code=$1; shift
  local msg="$*"
  local rc; rc=$(core_exit_of_code "$code")
  core_emit_event ERROR "$(core_source_of_code "$code")" "$code" "$msg"
  if [ "${CORE_JSON_MODE:-0}" = 1 ]; then
    core_envelope 0 "$code" '{}' "$(core_source_of_code "$code")" \
      "[{\"code\":\"$(core_json_escape "$code")\",\"message\":\"$(core_json_escape "$msg")\"}]"
  fi
  return "$rc"
}

# ── evt：事件与日志 ───────────────────────────────────────────────
evt_emit() { # --level L --source S --msg M [--code C] [--field K=V]... [--json]
  local level="" source="" msg="" code="" json=0 fields=""
  while [ $# -gt 0 ]; do
    case $1 in
      --level)  level=$2; shift 2 ;;
      --source) source=$2; shift 2 ;;
      --msg)    msg=$2; shift 2 ;;
      --code)   code=$2; shift 2 ;;
      --field)  fields="$fields $2"; shift 2 ;;
      --json)   json=1; shift ;;
      *) core_fail CORE-EVT-001 "事件参数未知: $1"; return $? ;;
    esac
  done
  if [ -z "$level" ] || [ -z "$source" ] || [ -z "$msg" ]; then
    core_fail CORE-EVT-001 "事件必需字段缺失（level/source/msg）"
    return $?
  fi
  case $level in
    DEBUG|INFO|WARN|ERROR) ;;
    *) core_fail CORE-EVT-002 "事件级别非法: $level"; return $? ;;
  esac
  # 凭据类键自动打码（REQ-CORE-004）
  local masked="" t lkey val
  for t in $fields; do
    lkey=$(printf '%s' "${t%%=*}" | tr 'A-Z' 'a-z')
    val=${t#*=}
    case $lkey in
      token|key|secret|password) val='***' ;;
    esac
    masked="$masked ${t%%=*}=$val"
  done
  core_emit_event "$level" "$source" "${code:--}" "$msg" "${masked:+ fields=[$masked ]}"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-EVT-000 '{}' core.evt
    return $?
  fi
  return 0
}

evt_set_trace() { # [trace] [--json]
  local t="" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --json) json=1; shift ;;
      *)      t=$1; shift ;;
    esac
  done
  if [ -z "$t" ]; then
    t="evt-$(date +%Y%m%d%H%M%S)-$(core_rand4)"
  fi
  printf '%s\n' "$t" > "$CORE_STATE_DIR/trace"
  core_emit_event INFO core.evt - "追踪标识已设置: $t"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-EVT-000 "{\"trace\":\"$(core_json_escape "$t")\"}" core.evt
    return $?
  fi
  printf 'trace=%s\n' "$t"
  return 0
}

evt_capture_begin() { # <item_id> [--json]
  local id="${1:-}"; shift 2>/dev/null || true
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  local from
  from=$(( $(wc -l < "$CORE_STATE_DIR/events.log" 2>/dev/null || printf '0') + 1 ))
  grep -v "^$id " "$CORE_STATE_DIR/captures.tsv" > "$CORE_STATE_DIR/captures.tsv.tmp" 2>/dev/null
  mv -f "$CORE_STATE_DIR/captures.tsv.tmp" "$CORE_STATE_DIR/captures.tsv"
  printf '%s %s\n' "$id" "$from" >> "$CORE_STATE_DIR/captures.tsv"
  core_emit_event INFO core.evt - "开始捕获: $id（自第 $from 行）"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-EVT-000 "{\"item_id\":\"$(core_json_escape "$id")\"}" core.evt
    return $?
  fi
  printf 'item_id=%s\n' "$id"
  return 0
}

evt_capture_end() { # <item_id> [--json]
  local id="${1:-}"; shift 2>/dev/null || true
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  local from
  from=$(sed -n "s/^$id //p" "$CORE_STATE_DIR/captures.tsv" | head -n 1)
  if [ -z "$from" ]; then
    core_fail CORE-EVT-001 "捕获未开始: $id"
    return $?
  fi
  local to
  to=$(wc -l < "$CORE_STATE_DIR/events.log" 2>/dev/null || printf '0')
  grep -v "^$id " "$CORE_STATE_DIR/captures.tsv" > "$CORE_STATE_DIR/captures.tsv.tmp" 2>/dev/null
  mv -f "$CORE_STATE_DIR/captures.tsv.tmp" "$CORE_STATE_DIR/captures.tsv"
  printf '%s %s %s\n' "$id" "$from" "$to" >> "$CORE_STATE_DIR/ranges.tsv"
  core_emit_event INFO core.evt - "结束捕获: $id（$from-$to）"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-EVT-000 "{\"from\":$from,\"to\":$to}" core.evt
    return $?
  fi
  printf 'from=%s\nto=%s\n' "$from" "$to"
  return 0
}

_log_shell() { # <level> --msg M [--field K=V]... [--json]
  local level=$1; shift
  local msg="" field="" json=0 t
  while [ $# -gt 0 ]; do
    case $1 in
      --msg)   msg=$2; shift 2 ;;
      --field) field="$field $2"; shift 2 ;;
      --json)  json=1; shift ;;
      *) shift ;;
    esac
  done
  set -- --level "$level" --source core.evt --msg "$msg"
  for t in $field; do set -- "$@" --field "$t"; done
  [ "$json" = 1 ] && set -- "$@" --json
  evt_emit "$@"
}
log_info()  { _log_shell INFO  "$@"; }
log_warn()  { _log_shell WARN  "$@"; }
log_error() { _log_shell ERROR "$@"; }
log_debug() { _log_shell DEBUG "$@"; }

# ── report：报告 ──────────────────────────────────────────────────
_rpt_require_state() {
  if [ ! -f "$CORE_STATE_DIR/report.env" ]; then
    core_fail CORE-REP-002 "报告未初始化"
    return 1
  fi
  return 0
}

_rpt_env() { sed -n "s/^$1=//p" "$CORE_STATE_DIR/report.env" | head -n 1; }
_rpt_sum() { sed -n "s/^$1=//p" "$CORE_STATE_DIR/report.summary" 2>/dev/null | head -n 1; }

# 由 report.env + report.summary + report.items 产出规范 YAML（report.yaml 唯一源）
_rpt_render_yaml() {
  local tr
  tr=$(cat "$CORE_STATE_DIR/trace" 2>/dev/null || printf '-')
  printf 'schema: report/v1\n'
  printf 'kind: "%s"\n' "$(core_json_escape "$(_rpt_env kind)")"
  printf 'trace: "%s"\n' "$(core_json_escape "$tr")"
  printf 'target:\n  solution: "%s"\n  host: "%s"\n' \
    "$(core_json_escape "$(_rpt_env solution)")" "$(core_json_escape "$(_rpt_env host)")"
  printf 'summary: {total: %s, pass: %s, fail: %s, skip: %s, verdict: %s}\n' \
    "$(_rpt_sum total)" "$(_rpt_sum pass)" "$(_rpt_sum fail)" "$(_rpt_sum skip)" "$(_rpt_sum verdict)"
  printf 'items:\n'
  local f id name st detail fix dur lref
  for f in $(ls "$CORE_STATE_DIR/report.items" 2>/dev/null | sort); do
    id=$(sed -n 's/^id=//p'           "$CORE_STATE_DIR/report.items/$f")
    name=$(sed -n 's/^name=//p'       "$CORE_STATE_DIR/report.items/$f")
    st=$(sed -n 's/^status=//p'       "$CORE_STATE_DIR/report.items/$f")
    detail=$(sed -n 's/^detail=//p'   "$CORE_STATE_DIR/report.items/$f")
    fix=$(sed -n 's/^fix=//p'         "$CORE_STATE_DIR/report.items/$f")
    dur=$(sed -n 's/^duration_ms=//p' "$CORE_STATE_DIR/report.items/$f")
    lref=$(sed -n 's/^log_ref=//p'    "$CORE_STATE_DIR/report.items/$f")
    printf '  - id: "%s"\n'     "$(core_json_escape "$id")"
    printf '    name: "%s"\n'   "$(core_json_escape "$name")"
    printf '    status: %s\n'   "$st"
    printf '    detail: "%s"\n' "$(core_json_escape "$detail")"
    printf '    fix: "%s"\n'    "$(core_json_escape "$fix")"
    [ -n "$dur" ] && printf '    duration_ms: %s\n' "$dur"
    [ -n "$lref" ] && printf '    log_ref: "%s"\n' "$(core_json_escape "$lref")"
  done
}

rpt_init() { # <kind> [--solution S] [--host H] [--json]
  local kind="${1:-}"
  shift 2>/dev/null
  local sol="" host="" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --solution) sol=$2; shift 2 ;;
      --host)     host=$2; shift 2 ;;
      --json)     json=1; shift ;;
      *) shift ;;
    esac
  done
  case $kind in
    preflight|verify|test|deploy) ;;
    *) core_fail CORE-REP-002 "报告类型不受支持: $kind"; return $? ;;
  esac
  if [ -z "$sol" ] || [ -z "$host" ]; then
    core_fail CORE-REP-002 "报告目标缺失（solution/host）"
    return $?
  fi
  rm -rf "$CORE_STATE_DIR/report.items"
  mkdir -p "$CORE_STATE_DIR/report.items"
  printf 'kind=%s\nsolution=%s\nhost=%s\n' "$kind" "$sol" "$host" > "$CORE_STATE_DIR/report.env"
  rm -f "$CORE_STATE_DIR/report.summary"
  core_emit_event INFO core.report - "报告已初始化: $kind target=$sol/$host"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-REP-000 \
      "{\"kind\":\"$(core_json_escape "$kind")\",\"solution\":\"$(core_json_escape "$sol")\",\"host\":\"$(core_json_escape "$host")\"}" core.report
    return $?
  fi
  printf 'kind=%s\nsolution=%s\nhost=%s\n' "$kind" "$sol" "$host"
  return 0
}

rpt_item() { # <id> <name> <PASS|FAIL|SKIP> [--fix F] [--detail D] [--duration-ms N] [--json]
  local id="${1:-}" name="${2:-}" st="${3:-}"
  if [ $# -ge 3 ]; then shift 3; fi
  local fix="" detail="" dur="" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --fix)         fix=$2; shift 2 ;;
      --detail)      detail=$2; shift 2 ;;
      --duration-ms) dur=$2; shift 2 ;;
      --json)        json=1; shift ;;
      *) shift ;;
    esac
  done
  _rpt_require_state || return $?
  case $st in
    PASS|FAIL|SKIP) ;;
    *) core_fail CORE-REP-002 "检查项状态非法: $st"; return $? ;;
  esac
  if [ "$st" = FAIL ] && [ -z "$fix" ]; then
    core_fail CORE-REP-001 "检查项 $id 状态为 FAIL 但未给修复建议"
    return $?
  fi
  local n idx_file range tr
  n=$(ls "$CORE_STATE_DIR/report.items" 2>/dev/null | wc -l)
  idx_file=$(printf '%s/%04d' "$CORE_STATE_DIR/report.items" $(( n + 1 )))
  {
    printf 'id=%s\n' "$id"
    printf 'name=%s\n' "$name"
    printf 'status=%s\n' "$st"
    printf 'detail=%s\n' "$detail"
    printf 'fix=%s\n' "$fix"
    [ -n "$dur" ] && printf 'duration_ms=%s\n' "$dur"
    range=$(sed -n "s/^$id \([0-9]*\) \([0-9]*\)\$/\1-\2/p" "$CORE_STATE_DIR/ranges.tsv" 2>/dev/null | head -n 1)
    if [ -n "$range" ]; then
      tr=$(cat "$CORE_STATE_DIR/trace" 2>/dev/null || printf '-')
      printf 'log_ref=%s#%s\n' "$tr" "$range"
    fi
  } > "$idx_file"
  core_emit_event INFO core.report - "检查项已追加: $id [$st]"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-REP-000 \
      "{\"id\":\"$(core_json_escape "$id")\",\"status\":\"$st\"}" core.report
    return $?
  fi
  printf 'id=%s\nstatus=%s\n' "$id" "$st"
  return 0
}

_rpt_finish_internal() { # 静默计算汇总写 report.summary；无条目时返回非零
  local n
  n=$(ls "$CORE_STATE_DIR/report.items" 2>/dev/null | wc -l)
  [ "$n" -gt 0 ] || return 1
  local pass=0 fail=0 skip=0 f st verdict
  for f in $(ls "$CORE_STATE_DIR/report.items" | sort); do
    st=$(sed -n 's/^status=//p' "$CORE_STATE_DIR/report.items/$f")
    case $st in
      PASS) pass=$(( pass + 1 )) ;;
      FAIL) fail=$(( fail + 1 )) ;;
      SKIP) skip=$(( skip + 1 )) ;;
    esac
  done
  if [ "$fail" -gt 0 ]; then verdict=FAILED
  elif [ "$pass" -gt 0 ]; then verdict=PASSED
  else verdict=SKIPPED
  fi
  printf 'total=%s\npass=%s\nfail=%s\nskip=%s\nverdict=%s\n' \
    "$n" "$pass" "$fail" "$skip" "$verdict" > "$CORE_STATE_DIR/report.summary"
  return 0
}

rpt_finish() { # [--json]
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  _rpt_require_state || return $?
  if ! _rpt_finish_internal; then
    core_fail CORE-REP-003 "报告不含任何条目"
    return $?
  fi
  local verdict
  verdict=$(_rpt_sum verdict)
  core_emit_event INFO core.report - "报告收尾: verdict=$verdict"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-REP-000 \
      "{\"total\":$(_rpt_sum total),\"pass\":$(_rpt_sum pass),\"fail\":$(_rpt_sum fail),\"skip\":$(_rpt_sum skip),\"verdict\":\"$verdict\"}" core.report
    return $?
  fi
  cat "$CORE_STATE_DIR/report.summary"
  return 0
}

# 解析自家规范产出的 report.yaml（行式约定），结果落 $CORE_STATE_DIR/parsed/
# schema 非 report/v1 → CORE-REP-002
_rpt_parse_yaml() {
  local file=$1
  local schema
  schema=$(sed -n 's/^schema: //p' "$file" | head -n 1)
  if [ "$schema" != "report/v1" ]; then
    core_fail CORE-REP-002 "报告 schema 版本不受支持: $schema"
    return $?
  fi
  rm -rf "$CORE_STATE_DIR/parsed"
  mkdir -p "$CORE_STATE_DIR/parsed/items"
  {
    printf 'schema=report/v1\n'
    sed -n 's/^kind: "\(.*\)"$/kind=\1/p'      "$file" | sed -e 's/\\"/"/g' -e 's/\\\\/\\/g'
    sed -n 's/^trace: "\(.*\)"$/trace=\1/p'    "$file" | sed -e 's/\\"/"/g' -e 's/\\\\/\\/g'
    sed -n 's/^  solution: "\(.*\)"$/solution=\1/p' "$file" | sed -e 's/\\"/"/g' -e 's/\\\\/\\/g'
    sed -n 's/^  host: "\(.*\)"$/host=\1/p'    "$file" | sed -e 's/\\"/"/g' -e 's/\\\\/\\/g'
    sed -n 's/^summary: {total: \([0-9]*\), pass: \([0-9]*\), fail: \([0-9]*\), skip: \([0-9]*\), verdict: \([A-Z]*\)}$/total=\1\npass=\2\nfail=\3\nskip=\4\nverdict=\5/p' "$file"
  } > "$CORE_STATE_DIR/parsed/header.env"
  awk -v outdir="$CORE_STATE_DIR/parsed/items" '
    BEGIN { n = 0 }
    /^items:/ { next }
    /^  - id: / {
      n++
      file = sprintf("%s/%04d", outdir, n)
      line = $0; sub(/^  - id: "/, "", line); sub(/"$/, "", line)
      gsub(/\\"/, "\"", line); gsub(/\\\\/, "\\", line)
      printf "id=%s\n", line > file
      next
    }
    /^    name: / {
      line = $0; sub(/^    name: "/, "", line); sub(/"$/, "", line)
      gsub(/\\"/, "\"", line); gsub(/\\\\/, "\\", line)
      printf "name=%s\n", line >> file
      next
    }
    /^    status: / {
      line = $0; sub(/^    status: /, "", line)
      printf "status=%s\n", line >> file
      next
    }
    /^    detail: / {
      line = $0; sub(/^    detail: "/, "", line); sub(/"$/, "", line)
      gsub(/\\"/, "\"", line); gsub(/\\\\/, "\\", line)
      printf "detail=%s\n", line >> file
      next
    }
    /^    fix: / {
      line = $0; sub(/^    fix: "/, "", line); sub(/"$/, "", line)
      gsub(/\\"/, "\"", line); gsub(/\\\\/, "\\", line)
      printf "fix=%s\n", line >> file
      next
    }
    /^    duration_ms: / {
      line = $0; sub(/^    duration_ms: /, "", line)
      printf "duration_ms=%s\n", line >> file
      next
    }
    /^    log_ref: / {
      line = $0; sub(/^    log_ref: "/, "", line); sub(/"$/, "", line)
      gsub(/\\"/, "\"", line); gsub(/\\\\/, "\\", line)
      printf "log_ref=%s\n", line >> file
      next
    }
  ' "$file"
  return 0
}

# 由 parsed/ 渲染 JSON（同一份 yaml 的派生）
_rpt_render_json() {
  local d="$CORE_STATE_DIR/parsed" first=1 f id name st detail fix dur lref
  printf '{"schema":"report/v1","kind":"%s","trace":"%s","target":{"solution":"%s","host":"%s"},"summary":{"total":%s,"pass":%s,"fail":%s,"skip":%s,"verdict":"%s"},"items":[' \
    "$(core_json_escape "$(sed -n 's/^kind=//p' "$d/header.env")")" \
    "$(core_json_escape "$(sed -n 's/^trace=//p' "$d/header.env")")" \
    "$(core_json_escape "$(sed -n 's/^solution=//p' "$d/header.env")")" \
    "$(core_json_escape "$(sed -n 's/^host=//p' "$d/header.env")")" \
    "$(sed -n 's/^total=//p' "$d/header.env")" \
    "$(sed -n 's/^pass=//p' "$d/header.env")" \
    "$(sed -n 's/^fail=//p' "$d/header.env")" \
    "$(sed -n 's/^skip=//p' "$d/header.env")" \
    "$(sed -n 's/^verdict=//p' "$d/header.env")"
  for f in $(ls "$d/items" 2>/dev/null | sort); do
    [ "$first" = 1 ] || printf ','
    first=0
    id=$(sed -n 's/^id=//p' "$d/items/$f")
    name=$(sed -n 's/^name=//p' "$d/items/$f")
    st=$(sed -n 's/^status=//p' "$d/items/$f")
    detail=$(sed -n 's/^detail=//p' "$d/items/$f")
    fix=$(sed -n 's/^fix=//p' "$d/items/$f")
    dur=$(sed -n 's/^duration_ms=//p' "$d/items/$f")
    lref=$(sed -n 's/^log_ref=//p' "$d/items/$f")
    printf '{"id":"%s","name":"%s","status":"%s","detail":"%s","fix":"%s"' \
      "$(core_json_escape "$id")" "$(core_json_escape "$name")" "$st" \
      "$(core_json_escape "$detail")" "$(core_json_escape "$fix")"
    [ -n "$dur" ] && printf ',"duration_ms":%s' "$dur"
    [ -n "$lref" ] && printf ',"log_ref":"%s"' "$(core_json_escape "$lref")"
    printf '}'
  done
  printf ']}\n'
}

# 由 parsed/ 渲染 Markdown（同一份 yaml 的派生；md 中信息不超出 yaml）
_rpt_render_md() {
  local d="$CORE_STATE_DIR/parsed" f id name st detail fix lref
  printf '# %s 报告\n\n' "$(sed -n 's/^kind=//p' "$d/header.env")"
  printf -- '- schema: report/v1\n'
  printf -- '- trace: %s\n' "$(sed -n 's/^trace=//p' "$d/header.env")"
  printf -- '- target: solution=%s host=%s\n' \
    "$(sed -n 's/^solution=//p' "$d/header.env")" "$(sed -n 's/^host=//p' "$d/header.env")"
  printf -- '- summary: total=%s pass=%s fail=%s skip=%s verdict=%s\n\n' \
    "$(sed -n 's/^total=//p' "$d/header.env")" "$(sed -n 's/^pass=//p' "$d/header.env")" \
    "$(sed -n 's/^fail=//p' "$d/header.env")" "$(sed -n 's/^skip=//p' "$d/header.env")" \
    "$(sed -n 's/^verdict=//p' "$d/header.env")"
  printf '| id | name | status | detail | fix |\n'
  printf '| --- | --- | --- | --- | --- |\n'
  for f in $(ls "$d/items" 2>/dev/null | sort); do
    id=$(sed -n 's/^id=//p' "$d/items/$f")
    name=$(sed -n 's/^name=//p' "$d/items/$f")
    st=$(sed -n 's/^status=//p' "$d/items/$f")
    detail=$(sed -n 's/^detail=//p' "$d/items/$f")
    fix=$(sed -n 's/^fix=//p' "$d/items/$f")
    printf '| %s | %s | %s | %s | %s |\n' \
      "$(printf '%s' "$id" | sed 's/|/\\|/g')" \
      "$(printf '%s' "$name" | sed 's/|/\\|/g')" \
      "$st" \
      "$(printf '%s' "$detail" | sed 's/|/\\|/g')" \
      "$(printf '%s' "$fix" | sed 's/|/\\|/g')"
  done
}

rpt_write() { # <out_dir> [--json]
  local out="${1:-}"
  shift 2>/dev/null
  local json=0 rc
  [ "${1:-}" = "--json" ] && json=1
  _rpt_require_state || return $?
  _rpt_finish_internal || true   # 写出前自动补齐汇总（幂等，可无显式 finish）
  if ! fs_ensure_dir "$out" >/dev/null; then
    core_fail CORE-FS-001 "报告输出目录不可写: $out"
    return $?
  fi
  local yaml_path="$out/report.yaml" json_path="$out/report.json" md_path="$out/report.md"
  _rpt_render_yaml > "$CORE_STATE_DIR/report.draft.yaml"
  # 内部 fs 调用的数据输出不进本函数 stdout（stdout 只出本函数数据）
  if ! fs_write_atomic "$yaml_path" --mode 0644 < "$CORE_STATE_DIR/report.draft.yaml" >/dev/null; then
    rm -f "$CORE_STATE_DIR/report.draft.yaml"
    core_fail CORE-FS-001 "报告 YAML 落盘失败: $yaml_path"
    return $?
  fi
  rm -f "$CORE_STATE_DIR/report.draft.yaml"
  # json 与 md 由同一份 yaml 渲染（contracts/core.yaml consistency_rule）
  _rpt_parse_yaml "$yaml_path"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    core_fail CORE-FS-001 "报告 YAML 回读失败"
    return $?
  fi
  _rpt_render_json > "$json_path.tmp"
  mv -f "$json_path.tmp" "$json_path"
  _rpt_render_md > "$md_path.tmp"
  mv -f "$md_path.tmp" "$md_path"
  core_emit_event INFO core.report - "报告已落盘: $yaml_path"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-REP-000 \
      "{\"yaml_path\":\"$(core_json_escape "$yaml_path")\",\"json_path\":\"$(core_json_escape "$json_path")\",\"md_path\":\"$(core_json_escape "$md_path")\"}" core.report
    return $?
  fi
  printf 'yaml_path=%s\njson_path=%s\nmd_path=%s\n' "$yaml_path" "$json_path" "$md_path"
  return 0
}

rpt_render_md() { # <yaml_path> [--json]
  local file="${1:-}"
  shift 2>/dev/null
  local json=0 rc
  [ "${1:-}" = "--json" ] && json=1
  if [ ! -r "$file" ]; then
    core_fail CORE-REP-002 "报告文件不可读: $file"
    return $?
  fi
  # 不能写 `if ! parse; then return $?`——取反会把 $? 变 0
  _rpt_parse_yaml "$file"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"   # schema 不支持已在 _rpt_parse_yaml 经 core_fail 报 CORE-REP-002
  fi
  core_emit_event INFO core.report - "报告重新渲染: $file"
  if [ "$json" = 1 ]; then
    local md
    md=$(_rpt_render_md)
    CORE_JSON_MODE=1 core_envelope 1 CORE-REP-000 "{\"md\":\"$(core_json_escape "$md")\"}" core.report
    return $?
  fi
  _rpt_render_md
  return 0
}

# ── fs：文件系统 ──────────────────────────────────────────────────
fs_write_atomic() { # <path> [--mode 0600] [--owner PUID:PGID] [--json]（内容经 stdin）
  local path="${1:-}"
  shift 2>/dev/null
  local mode="0600" owner="" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --mode) mode=$2; shift 2 ;;
      --owner) owner=$2; shift 2 ;;
      --json) json=1; shift ;;
      *) shift ;;
    esac
  done
  local dir
  dir=$(dirname -- "$path")
  if [ ! -d "$dir" ]; then
    core_fail CORE-FS-001 "目标目录不存在: $dir"
    return $?
  fi
  local tmp="$dir/.core-atomic.$$"
  # 子壳探测可写性：dash 下特殊内建的重定向失败会中止脚本，必须隔离
  if ! ( : > "$tmp" ); then
    core_fail CORE-FS-001 "目标路径不可写: $dir"
    return $?
  fi
  if ! cat > "$tmp"; then
    rm -f -- "$tmp"
    core_fail CORE-FS-004 "原子写中途失败"
    return $?
  fi
  if [ "${CORE_FAULT_CHMOD:-0}" = 1 ]; then
    rm -f -- "$tmp"
    core_fail CORE-FS-002 "权限收敛失败（注入）"
    return $?
  fi
  if ! chmod -- "$mode" "$tmp"; then
    rm -f -- "$tmp"
    core_fail CORE-FS-002 "权限收敛失败"
    return $?
  fi
  if [ -n "$owner" ] && ! chown -- "$owner" "$tmp"; then
    rm -f -- "$tmp"
    core_fail CORE-FS-003 "属主变更失败"
    return $?
  fi
  if [ "${CORE_FAULT_RENAME_EXDEV:-0}" = 1 ]; then
    rm -f -- "$tmp"
    core_fail CORE-FS-004 "跨文件系统改名失败（注入）"
    return $?
  fi
  if ! mv -f -- "$tmp" "$path"; then
    rm -f -- "$tmp"
    core_fail CORE-FS-001 "改名落位失败: $path"
    return $?
  fi
  core_emit_event INFO core.fs - "原子写入完成: $path"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-FS-000 \
      "{\"path\":\"$(core_json_escape "$path")\",\"mode\":\"$mode\"}" core.fs
    return $?
  fi
  printf 'path=%s\nmode=%s\n' "$path" "$mode"
  return 0
}

fs_ensure_dir() { # <path> [--mode 0755] [--owner PUID:PGID] [--json]
  local path="${1:-}"
  shift 2>/dev/null
  local mode="0755" owner="" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --mode) mode=$2; shift 2 ;;
      --owner) owner=$2; shift 2 ;;
      --json) json=1; shift ;;
      *) shift ;;
    esac
  done
  if [ -e "$path" ] && [ ! -d "$path" ]; then
    core_fail CORE-FS-001 "路径存在且非目录: $path"
    return $?
  fi
  if [ ! -d "$path" ]; then
    if ! mkdir -p -- "$path"; then
      core_fail CORE-FS-001 "目录创建失败: $path"
      return $?
    fi
    if ! chmod -- "$mode" "$path"; then
      core_fail CORE-FS-002 "权限收敛失败"
      return $?
    fi
    if [ -n "$owner" ] && ! chown -- "$owner" "$path"; then
      core_fail CORE-FS-002 "属主收敛失败"
      return $?
    fi
  else
    if ! chmod -- "$mode" "$path"; then
      core_fail CORE-FS-002 "权限收敛失败"
      return $?
    fi
    if [ -n "$owner" ] && ! chown -- "$owner" "$path"; then
      core_fail CORE-FS-002 "属主收敛失败"
      return $?
    fi
  fi
  core_emit_event INFO core.fs - "目录已就绪: $path"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-FS-000 \
      "{\"path\":\"$(core_json_escape "$path")\",\"mode\":\"$mode\"}" core.fs
    return $?
  fi
  printf 'path=%s\nmode=%s\n' "$path" "$mode"
  return 0
}

fs_chown_recursive() { # <path> <owner> [--json]
  local path="${1:-}" owner="${2:-}"
  shift 2>/dev/null
  shift 2>/dev/null
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  if [ -z "$owner" ]; then
    core_fail CORE-FS-003 "属主未指定"
    return $?
  fi
  if [ ! -e "$path" ]; then
    core_fail CORE-FS-003 "目标不存在: $path"
    return $?
  fi
  if ! chown -R -- "$owner" "$path"; then
    core_fail CORE-FS-003 "属主变更失败: $path"
    return $?
  fi
  core_emit_event INFO core.fs - "递归属主完成: $path → $owner"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-FS-000 \
      "{\"path\":\"$(core_json_escape "$path")\",\"owner\":\"$(core_json_escape "$owner")\"}" core.fs
    return $?
  fi
  printf 'path=%s\nowner=%s\n' "$path" "$owner"
  return 0
}

fs_check_secure() { # <path> [--expect-owner NAME|UID] [--json]
  local path="${1:-}"
  shift 2>/dev/null
  local expect="" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --expect-owner) expect=$2; shift 2 ;;
      --json) json=1; shift ;;
      *) shift ;;
    esac
  done
  if [ ! -f "$path" ]; then
    core_fail CORE-AUTH-004 "凭据文件不存在: $path"
    return $?
  fi
  local m
  m=$(stat -c '%a' -- "$path")
  if [ "$m" != "600" ]; then
    core_fail CORE-AUTH-004 "凭据文件权限过宽: $path（$m）"
    return $?
  fi
  if [ -n "$expect" ]; then
    case $expect in
      *[!0-9]*)
        [ "$(stat -c '%U' -- "$path")" = "$expect" ] || {
          core_fail CORE-AUTH-004 "凭据文件属主不符: $path（期望 $expect）"
          return $?
        }
        ;;
      *)
        [ "$(stat -c '%u' -- "$path")" = "$expect" ] || {
          core_fail CORE-AUTH-004 "凭据文件属主不符: $path（期望 uid=$expect）"
          return $?
        }
        ;;
    esac
  else
    [ "$(stat -c '%u' -- "$path")" = "$(id -u)" ] || {
      core_fail CORE-AUTH-004 "凭据文件属主非当前用户: $path"
      return $?
    }
  fi
  core_emit_event INFO core.fs - "凭据文件合规: $path"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-FS-000 \
      "{\"path\":\"$(core_json_escape "$path")\",\"mode\":\"$m\",\"owner\":\"$(stat -c '%U:%G' -- "$path")\"}" core.fs
    return $?
  fi
  printf 'path=%s\nmode=%s\nowner=%s\n' "$path" "$m" "$(stat -c '%U:%G' -- "$path")"
  return 0
}

fs_temp_cleanup() { # <dir> <prefix> [--json]
  local dir="${1:-}" prefix="${2:-}"
  shift 2>/dev/null
  shift 2>/dev/null
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  local removed=0 f
  if [ -d "$dir" ]; then
    for f in "$dir"/*; do
      [ -f "$f" ] || continue
      case ${f##*/} in
        "$prefix"*) rm -f -- "$f" && removed=$(( removed + 1 )) ;;
      esac
    done
  fi
  core_emit_event INFO core.fs - "临时文件清理完成: $dir/$prefix*（removed=$removed）"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-FS-000 "{\"removed\":$removed}" core.fs
    return $?
  fi
  printf 'removed=%s\n' "$removed"
  return 0
}

# ── auth：凭据（步骤 3）───────────────────────────────────────────
# 值统一经 stdin 传入，不进 argv（argv 会被 ps 看到）；值不写入任何日志与事件。
# 归一规则（sh/py 一致）：先剥全部 \r，再剥尾部换行——token_get 文件源、
# token_set 写入、token_validate 校验共用。
_core_token_from_stdin() {
  cat | tr -d '\r'
}

token_get() { # <var> [--file PATH] [--source env|file|auto] [--json]
  local var="${1:-}"
  if [ $# -gt 0 ]; then shift; fi
  local file="" source="auto" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --file)   file=$2; shift 2 ;;
      --source) source=$2; shift 2 ;;
      --json)   json=1; shift ;;
      *) shift ;;
    esac
  done
  case $var in
    ''|*[!A-Za-z0-9_]*|[0-9]*)
      core_fail CORE-AUTH-001 "凭据变量名非法: $var"
      return $?
      ;;
  esac
  local v="" got=""
  case $source in
    env|auto)
      # set -u 安全：unset 变量取空（eval 内 - 兜底），不入日志
      eval "v=\${$var-}"
      # $() 剥尾部换行，tr 剥 \r——与文件源同一归一规则
      v=$(printf '%s' "$v" | tr -d '\r')
      [ -n "$v" ] && got=env
      ;;
  esac
  if [ -z "$got" ] && { [ "$source" = file ] || [ "$source" = auto ]; }; then
    if [ -n "$file" ] && [ -f "$file" ]; then
      v=$(cat "$file" | tr -d '\r')
      [ -n "$v" ] && got=file
    fi
  fi
  if [ -z "$got" ]; then
    core_fail CORE-AUTH-001 "凭据为空: env 与文件双源均未取得值"
    return $?
  fi
  core_emit_event INFO core.auth - "凭据已读取: var=$var 来源=$got"   # 值不进日志
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-AUTH-000 \
      "{\"value\":\"$(core_json_escape "$v")\",\"source\":\"$got\"}" core.auth
    return $?
  fi
  printf 'value=%s\n' "$v"
  return 0
}

token_set() { # <file> [--json]（值经 stdin；写入 0600；不导出环境变量）
  local file="${1:-}"
  shift 2>/dev/null
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  if [ -z "$file" ]; then
    core_fail CORE-AUTH-002 "目标文件未指定"
    return $?
  fi
  local v
  v=$(_core_token_from_stdin)
  case $v in
    CHANGE_ME_*)
      core_fail CORE-AUTH-002 "凭据为占位值: CHANGE_ME_*"
      return $?
      ;;
    '<'*'>')
      core_fail CORE-AUTH-002 "凭据为占位值: <...>"
      return $?
      ;;
  esac
  if [ "${#v}" -lt 8 ]; then
    core_fail CORE-AUTH-003 "凭据长度不足: ${#v}（最短 8）"
    return $?
  fi
  local rc
  printf '%s' "$v" | fs_write_atomic "$file" --mode 0600 >/dev/null
  rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"   # fs 失败码（如 CORE-FS-002）原样上抛（契约 returns 1.2）
  fi
  core_emit_event INFO core.auth - "凭据已写入: $file"   # 值不进日志
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-AUTH-000 \
      "{\"file\":\"$(core_json_escape "$file")\",\"mode\":\"0600\"}" core.auth
    return $?
  fi
  printf 'file=%s\nmode=0600\n' "$file"
  return 0
}

token_validate() { # [--min-length N]（值经 stdin；三种失败三个语义码）
  local min="8" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --min-length) min=$2; shift 2 ;;
      --json)       json=1; shift ;;
      *) shift ;;
    esac
  done
  case $min in
    ''|*[!0-9]*)
      printf 'token_validate: 非法最短长度: %s\n' "$min" >&2
      return 1
      ;;
  esac
  local v
  v=$(_core_token_from_stdin)
  if [ -z "$v" ]; then
    core_fail CORE-AUTH-001 "凭据为空"
    return $?
  fi
  case $v in
    CHANGE_ME_*)
      core_fail CORE-AUTH-002 "凭据为占位值: CHANGE_ME_*"
      return $?
      ;;
    '<'*'>')
      core_fail CORE-AUTH-002 "凭据为占位值: <...>"
      return $?
      ;;
  esac
  if [ "${#v}" -lt "$min" ]; then
    core_fail CORE-AUTH-003 "凭据长度不足: ${#v}（最短 $min）"
    return $?
  fi
  core_emit_event INFO core.auth - "凭据校验通过（长度 ${#v}）"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-AUTH-000 "{\"length\":${#v}}" core.auth
    return $?
  fi
  printf 'length=%s\n' "${#v}"
  return 0
}

token_mask() { # （值经 stdin；恒输出 ***，不保留长度信息）
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  cat >/dev/null   # 消费输入，内容不使用
  core_emit_event INFO core.auth - "凭据已脱敏: ***"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-AUTH-000 '{"masked":"***"}' core.auth
    return $?
  fi
  printf '%s\n' 'masked=***'
  return 0
}

token_delete() { # <file> [--force] [--json]（删除前经确认闸门：非交互未确认 exit 64）
  local file="${1:-}"
  shift 2>/dev/null
  local force=0 json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --force) force=1; shift ;;
      --json)  json=1; shift ;;
      *) shift ;;
    esac
  done
  if [ -z "$file" ]; then
    core_fail CORE-FS-001 "目标文件未指定"
    return $?
  fi
  if [ ! -e "$file" ]; then
    core_emit_event INFO core.auth - "凭据文件本不存在: $file"
    if [ "$json" = 1 ]; then
      CORE_JSON_MODE=1 core_envelope 1 CORE-AUTH-000 \
        "{\"file\":\"$(core_json_escape "$file")\",\"exists\":false}" core.auth
      return $?
    fi
    printf 'file=%s\nexists=false\n' "$file"
    return 0
  fi
  if [ "$force" != 1 ]; then
    if [ -t 0 ]; then
      printf '%s' "确认删除凭据文件 $file? [y/N] " >&2
      local ans=""
      IFS= read -r ans </dev/tty 2>/dev/null || ans=""
      case $ans in
        y|Y|yes|YES|Yes) ;;
        *)
          core_fail DEPLOY-USR-001 "用户中止: 未确认删除 $file"
          return $?
          ;;
      esac
    else
      core_fail CONF-001 "非交互模式需要确认: 删除 $file（--force 跳过）"
      return $?
    fi
  fi
  rm -f -- "$file"
  if [ $? -ne 0 ]; then
    core_fail CORE-FS-001 "凭据文件删除失败: $file"
    return $?
  fi
  core_emit_event INFO core.auth - "凭据文件已删除: $file"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-AUTH-000 \
      "{\"file\":\"$(core_json_escape "$file")\",\"exists\":false}" core.auth
    return $?
  fi
  printf 'file=%s\nexists=false\n' "$file"
  return 0
}

# ── util / time / version（步骤 3 扩展）──────────────────────────
util_probe_tcp() { # <host> <port> [--timeout-s N] [--json]
  local host="${1:-}" port="${2:-}"
  if [ $# -ge 2 ]; then shift 2; fi
  local to="2" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --timeout-s) to=$2; shift 2 ;;
      --json) json=1; shift ;;
      *) shift ;;
    esac
  done
  if [ -z "$host" ] || [ -z "$port" ]; then
    core_fail CORE-UTIL-001 "探测参数缺失"
    return $?
  fi
  local rc=1
  if command -v bash >/dev/null 2>&1; then
    timeout "$to" bash -c 'exec 3<>/dev/tcp/$1/$2' _ "$host" "$port" >/dev/null 2>&1
    rc=$?
  elif command -v nc >/dev/null 2>&1; then
    nc -z -w "$to" -- "$host" "$port" >/dev/null 2>&1
    rc=$?
  else
    # 兜底：解析 /proc/net/tcp(6) 的 LISTEN 状态（仅本机探测语义）
    local hp
    hp=$(printf ':%04X' "$port" 2>/dev/null) || hp=""
    if [ -n "$hp" ] && awk -v h="$hp" '$2 ~ h"$" && $4 == "0A"' /proc/net/tcp /proc/net/tcp6 2>/dev/null | grep -q .; then
      rc=0
    else
      rc=1
    fi
  fi
  if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
    core_fail CORE-UTIL-002 "端口探测超时: $host:$port（${to}s）"
    return $?
  fi
  if [ "$rc" -eq 0 ]; then
    core_emit_event INFO core.util - "端口可达: $host:$port"
    if [ "$json" = 1 ]; then
      CORE_JSON_MODE=1 core_envelope 1 CORE-UTIL-000 \
        "{\"host\":\"$(core_json_escape "$host")\",\"port\":$port,\"reachable\":true}" core.util
      return $?
    fi
    printf 'host=%s\nport=%s\nreachable=true\n' "$host" "$port"
    return 0
  fi
  # 契约声明：不通 = 退出 1 且无语义码（非错误结果），事件流仍记录
  core_emit_event INFO core.util - "端口不可达: $host:$port"
  return 1
}

util_disk_free() { # <path> [--json]
  local path="${1:-}"
  shift 2>/dev/null
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  # 路径不存在时回退至最近存在的祖先目录（契约仅声明成功返回）
  local probe="$path"
  while [ ! -e "$probe" ] && [ "$probe" != "/" ]; do
    probe=$(dirname -- "$probe")
  done
  [ "$probe" = "/" ] && [ ! -e "$probe" ] && probe="/"
  local mb
  mb=$(df -Pm -- "$probe" 2>/dev/null | awk 'NR == 2 { print $4 }')
  case ${mb:-} in
    ''|*[!0-9]*)
      core_fail CORE-FS-001 "磁盘余量不可得: $path"
      return $?
      ;;
  esac
  core_emit_event INFO core.util - "磁盘余量: $path → ${mb}MB"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-UTIL-000 "{\"free_mb\":$mb,\"path\":\"$(core_json_escape "$path")\"}" core.util
    return $?
  fi
  printf 'free_mb=%s\npath=%s\n' "$mb" "$path"
  return 0
}

time_now_iso() { # [--json]
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  local ts
  ts=$(core_now_iso)
  core_emit_event INFO core.time - "当前时刻: $ts"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-TIME-000 "{\"ts\":\"$ts\"}" core.time
    return $?
  fi
  printf 'ts=%s\n' "$ts"
  return 0
}

_ver_core() { # <v> → 剥 v 前缀与 -suffix 的核心版本号；非法则 core_fail CORE-VER-001
  local v=$1 core
  core=$(printf '%s' "$v" | sed -e 's/^v//' -e 's/-.*$//')
  case $v in
    v*) ;;
  esac
  if [ -z "$core" ] || ! printf '%s' "$core" | grep -Eq '^[0-9]+([.][0-9]+)*$'; then
    core_fail CORE-VER-001 "版本号格式非法: $v"
    return 1
  fi
  printf '%s' "$core"
}

_ver_cmp() { # <a> <b> → -1|0|1（逐段数字比较，尾部缺省段按 0 补齐）
  local a b a2 b2 i ca cb
  a=$(printf '%s' "$1" | sed 's/[.]0*$//')
  b=$(printf '%s' "$2" | sed 's/[.]0*$//')
  a=${a:-0}
  b=${b:-0}
  i=1
  while :; do
    ca=$(printf '%s' "$a" | cut -d. -f"$i")
    cb=$(printf '%s' "$b" | cut -d. -f"$i")
    if [ -n "$ca" ] && [ -n "$cb" ]; then
      if [ "$ca" -lt "$cb" ]; then printf -- '-1'; return 0; fi
      if [ "$ca" -gt "$cb" ]; then printf '1'; return 0; fi
      i=$(( i + 1 ))
      continue
    fi
    break
  done
  if [ "${#a}" -lt "${#b}" ]; then printf -- '-1'
  elif [ "${#a}" -gt "${#b}" ]; then printf '1'
  else printf '0'
  fi
  return 0
}

ver_compare() { # <a> <b> [--json] —— 退出码恒 0，结果在数据（-1/0/1）
  local a="${1:-}" b="${2:-}"
  if [ $# -ge 2 ]; then shift 2; fi
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  local ca cb r
  ca=$(_ver_core "$a") || return $?
  cb=$(_ver_core "$b") || return $?
  r=$(_ver_cmp "$ca" "$cb")
  core_emit_event INFO core.version - "版本比较: $a vs $b → $r"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-VER-000 "{\"compare\":$r}" core.version
    return $?
  fi
  printf 'compare=%s\n' "$r"
  return 0
}

ver_parse() { # <v> [--json]
  local v="${1:-}"
  shift 2>/dev/null
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  local core
  core=$(_ver_core "$v") || return $?
  core_emit_event INFO core.version - "版本解析: $v → $core"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-VER-000 "{\"version\":\"$core\"}" core.version
    return $?
  fi
  printf 'version=%s\n' "$core"
  return 0
}

util_rand() { # [--len N] [--charset SET] [--json]（/dev/urandom；字符集为 tr 语法）
  local len="16" charset="a-zA-Z0-9" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --len)     len=$2; shift 2 ;;
      --charset) charset=$2; shift 2 ;;
      --json)    json=1; shift ;;
      *) shift ;;
    esac
  done
  case $len in
    ''|*[!0-9]*)
      core_fail CORE-UTIL-001 "随机长度非法: $len"
      return $?
      ;;
  esac
  if [ "$len" -le 0 ]; then
    core_fail CORE-UTIL-001 "随机长度非法: $len"
    return $?
  fi
  if [ "${CORE_FAULT_URANDOM:-0}" = 1 ] || [ ! -r /dev/urandom ]; then
    core_fail CORE-UTIL-001 "随机源不可用: /dev/urandom"
    return $?
  fi
  local v
  v=$(tr -dc "$charset" < /dev/urandom 2>/dev/null | head -c "$len")
  if [ "${#v}" -ne "$len" ]; then
    core_fail CORE-UTIL-001 "随机源不可用: 产出不足（检查字符集语法）"
    return $?
  fi
  core_emit_event INFO core.util - "随机串已生成: len=$len"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-UTIL-000 \
      "{\"value\":\"$(core_json_escape "$v")\",\"len\":$len}" core.util
    return $?
  fi
  printf 'value=%s\n' "$v"
  return 0
}

util_sanitize() { # <s> [--pattern P] [--json]（删除模式外字符；pattern 为 [类] 或裸类）
  local s="${1:-}"
  if [ $# -gt 0 ]; then shift; fi
  local pattern="[a-z0-9-]" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --pattern) pattern=$2; shift 2 ;;
      --json)    json=1; shift ;;
      *) shift ;;
    esac
  done
  local cls="$pattern"
  case $cls in
    \[*\]) cls=${cls#\[}; cls=${cls%\]} ;;
  esac
  local v
  v=$(printf '%s' "$s" | tr -dc "$cls" 2>/dev/null)
  core_emit_event INFO core.util - "字符串已净化: 保留 ${#v} 字符"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-UTIL-000 \
      "{\"value\":\"$(core_json_escape "$v")\"}" core.util
    return $?
  fi
  printf 'value=%s\n' "$v"
  return 0
}

util_retry() { # [--max N] [--delay-s S] -- <cmd...>（退避 = delay×已失败次数；耗尽 exit 1 无语义码）
  local max="3" delay="1" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --max)     max=$2; shift 2 ;;
      --delay-s) delay=$2; shift 2 ;;
      --json)    json=1; shift ;;
      --)        shift; break ;;
      *)         break ;;
    esac
  done
  if [ $# -eq 0 ]; then
    core_fail CORE-UTIL-001 "重试命令未指定"
    return $?
  fi
  case $max in ''|*[!0-9]*) core_fail CORE-UTIL-001 "重试上限非法: $max"; return $? ;; esac
  [ "$max" -gt 0 ] || { core_fail CORE-UTIL-001 "重试上限非法: $max"; return $?; }
  case $delay in ''|*[!0-9]*) core_fail CORE-UTIL-001 "重试间隔非法: $delay"; return $? ;; esac
  local attempt=0 rc=0
  while [ "$attempt" -lt "$max" ]; do
    attempt=$(( attempt + 1 ))
    "$@" >&2
    rc=$?
    if [ "$rc" -eq 0 ]; then
      break
    fi
    if [ "$attempt" -lt "$max" ] && [ "$delay" -gt 0 ]; then
      sleep $(( delay * attempt ))
    fi
  done
  if [ "$rc" -eq 0 ]; then
    core_emit_event INFO core.util - "重试成功: 第 $attempt 次尝试"
    if [ "$json" = 1 ]; then
      CORE_JSON_MODE=1 core_envelope 1 CORE-UTIL-000 "{\"attempts\":$attempt}" core.util
      return $?
    fi
    printf 'attempts=%s\n' "$attempt"
    return 0
  fi
  # 契约声明：重试耗尽 = 退出 1 且无语义码（非错误结果），事件流仍记录
  core_emit_event INFO core.util - "重试耗尽: 共 $attempt 次"
  return 1
}

_core_un_octal() { # 剥十进制前导零，避免 dash 把 08/09 当八进制（Illegal number）
  local v=$1
  case $v in
    0[0-9]) printf '%s' "${v#0}" ;;
    *)      printf '%s' "$v" ;;
  esac
}

time_to_epoch() { # <iso> [--json]（缺省时区按 UTC；月份天数不校验，双实现一致）
  local iso="${1:-}"
  shift 2>/dev/null
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  local tail="$iso" tz=""
  case $tail in
    *Z)
      tz=Z
      tail=${tail%Z}
      ;;
    *[+-][0-9][0-9]:[0-9][0-9])
      tz=$(printf '%s' "$tail" | grep -Eo '[+-][0-9]{2}:[0-9]{2}$')
      tail=${tail%"$tz"}
      ;;
  esac
  if ! printf '%s' "$tail" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}:[0-9]{2}$'; then
    core_fail CORE-TIME-001 "时间格式无法解析: $iso"
    return $?
  fi
  local y mo d h mi s
  y=$(printf '%s'  "$tail" | cut -c1-4)
  mo=$(_core_un_octal "$(printf '%s' "$tail" | cut -c6-7)")
  d=$(_core_un_octal "$(printf '%s' "$tail" | cut -c9-10)")
  h=$(_core_un_octal "$(printf '%s' "$tail" | cut -c12-13)")
  mi=$(_core_un_octal "$(printf '%s' "$tail" | cut -c15-16)")
  s=$(_core_un_octal "$(printf '%s' "$tail" | cut -c18-19)")
  if [ "$y" -lt 1 ] || [ "$mo" -lt 1 ] || [ "$mo" -gt 12 ] \
     || [ "$d" -lt 1 ] || [ "$d" -gt 31 ] \
     || [ "$h" -gt 23 ] || [ "$mi" -gt 59 ] || [ "$s" -gt 59 ]; then
    core_fail CORE-TIME-001 "时间字段越界: $iso"
    return $?
  fi
  local off=0
  if [ -n "$tz" ] && [ "$tz" != Z ]; then
    local sign oh om
    sign=${tz%${tz#?}}
    oh=$(_core_un_octal "$(printf '%s' "$tz" | cut -c2-3)")
    om=$(_core_un_octal "$(printf '%s' "$tz" | cut -c5-6)")
    off=$(( oh * 3600 + om * 60 ))
    if [ "$sign" = + ]; then
      off=$(( -off ))   # UTC = 墙钟 - 偏移
    fi
  fi
  # days_from_civil（Hinnant）：1/2 月归入前一年；y ≥ 1；两实现对正数同用整除
  local yy=$y
  if [ "$mo" -le 2 ]; then
    yy=$(( y - 1 ))
  fi
  local era=$(( yy / 400 ))
  local yoe=$(( yy - era * 400 ))
  local mp=$((( mo + 9 ) % 12 ))
  local doy=$((( (153 * mp + 2) / 5 ) + d - 1 ))
  local doe=$(( yoe * 365 + yoe / 4 - yoe / 100 + doy ))
  local days=$(( era * 146097 + doe - 719468 ))
  local epoch=$(( days * 86400 + h * 3600 + mi * 60 + s + off ))
  core_emit_event INFO core.time - "时间已转换: $iso → $epoch"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-TIME-000 "{\"epoch\":$epoch}" core.time
    return $?
  fi
  printf 'epoch=%s\n' "$epoch"
  return 0
}

time_humanize() { # <seconds> [--json]（格式：天/小时/分钟/秒，零单位省略，全零为「0秒」）
  local secs="${1:-}"
  shift 2>/dev/null
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  case $secs in
    ''|*[!0-9]*)
      # 契约仅声明成功返回；非法输入按参数错误裸退 1（errors.yaml exit 1 = 参数/运行错误）
      printf 'time_humanize: 非法秒数: %s\n' "$secs" >&2
      return 1
      ;;
  esac
  local d=$(( secs / 86400 ))  rem=$(( secs % 86400 ))
  local h=$(( rem / 3600 ))    rem2=$(( rem % 3600 ))
  local mi=$(( rem2 / 60 ))    s=$(( rem2 % 60 ))
  local out=""
  [ "$d" -gt 0 ]  && out="${out}${d}天"
  [ "$h" -gt 0 ]  && out="${out}${h}小时"
  [ "$mi" -gt 0 ] && out="${out}${mi}分钟"
  [ "$s" -gt 0 ]  && out="${out}${s}秒"
  [ -n "$out" ] || out=0秒
  core_emit_event INFO core.time - "时长换算: $secs → $out"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-TIME-000 \
      "{\"human\":\"$(core_json_escape "$out")\",\"seconds\":$secs}" core.time
    return $?
  fi
  printf 'human=%s\n' "$out"
  return 0
}

# ── 横切：确认闸门 / lock / env / net（步骤 4）────────────────────
confirm_or_exit() { # <prompt> [--yes] [--json]（0=确认；64=非交互需确认 CONF-001；130=用户拒绝 DEPLOY-USR-001）
  local prompt="${1:-}"
  shift 2>/dev/null
  local yes=0 json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --yes)  yes=1; shift ;;
      --json) json=1; shift ;;
      *) shift ;;
    esac
  done
  if [ -z "$prompt" ]; then
    printf 'confirm_or_exit: 确认提示缺失\n' >&2
    return 1
  fi
  if [ "$yes" = 1 ]; then
    core_emit_event INFO core.confirm - "已确认(显式): $prompt"
    if [ "$json" = 1 ]; then
      CORE_JSON_MODE=1 core_envelope 1 CONF-000 '{"confirmed":true}' core.confirm
      return $?
    fi
    printf 'confirmed=true\n'
    return 0
  fi
  if [ -t 0 ]; then
    printf '%s' "$prompt [y/N] " >&2
    local ans=""
    IFS= read -r ans </dev/tty 2>/dev/null || ans=""
    case $ans in
      y|Y|yes|YES|Yes)
        core_emit_event INFO core.confirm - "已确认(交互): $prompt"
        if [ "$json" = 1 ]; then
          CORE_JSON_MODE=1 core_envelope 1 CONF-000 '{"confirmed":true}' core.confirm
          return $?
        fi
        printf 'confirmed=true\n'
        return 0
        ;;
      *)
        core_fail DEPLOY-USR-001 "用户中止: $prompt"
        return $?
        ;;
    esac
  fi
  core_fail CONF-001 "非交互模式需要确认: $prompt（--yes 跳过）"
  return $?
}

lock_acquire() { # <name> [--json]（原子 mkdir 锁；冲突 CORE-LOCK-001 exit 6）
  local name="${1:-}"
  shift 2>/dev/null
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  if [ -z "$name" ]; then
    printf 'lock_acquire: 锁名缺失\n' >&2
    return 1
  fi
  local dir="$CORE_STATE_DIR/locks"
  mkdir -p "$dir" 2>/dev/null || {
    core_fail CORE-FS-001 "锁目录不可创建: $dir"
    return $?
  }
  if ! mkdir "$dir/$name" 2>/dev/null; then
    core_fail CORE-LOCK-001 "获取锁失败，已有同名操作在执行: $name"
    return $?
  fi
  printf '%s\n' "$$" > "$dir/$name/pid"
  core_emit_event INFO core.lock - "锁已获取: $name（pid=$$）"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-LOCK-000 \
      "{\"name\":\"$(core_json_escape "$name")\"}" core.lock
    return $?
  fi
  printf 'name=%s\n' "$name"
  return 0
}

lock_release() { # <name> [--json]（幂等：已释放或本不存在均成功）
  local name="${1:-}"
  shift 2>/dev/null
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  if [ -z "$name" ]; then
    printf 'lock_release: 锁名缺失\n' >&2
    return 1
  fi
  local lock="$CORE_STATE_DIR/locks/$name"
  [ -d "$lock" ] && rm -rf -- "$lock"
  core_emit_event INFO core.lock - "锁已释放或本不存在: $name"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-LOCK-000 \
      "{\"name\":\"$(core_json_escape "$name")\"}" core.lock
    return $?
  fi
  printf 'name=%s\n' "$name"
  return 0
}

env_require() { # [--deploy-root PATH] [--json]（缺省读 DEPLOY_ROOT；探针文件实测可写）
  local root="" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --deploy-root) root=$2; shift 2 ;;
      --json)        json=1; shift ;;
      *) shift ;;
    esac
  done
  if [ -z "$root" ]; then
    root=${DEPLOY_ROOT:-}
  fi
  if [ -z "$root" ]; then
    core_fail CORE-ENV-001 "部署根未设置（--deploy-root 或环境变量 DEPLOY_ROOT）"
    return $?
  fi
  if [ ! -d "$root" ]; then
    core_fail CORE-ENV-001 "部署根不存在或非目录: $root"
    return $?
  fi
  local probe="$root/.core-env-probe.$$"
  if ! ( : > "$probe" ) 2>/dev/null; then
    core_fail CORE-ENV-001 "部署根不可写: $root"
    return $?
  fi
  rm -f -- "$probe"
  core_emit_event INFO core.env - "部署根可用: $root"
  if [ "$json" = 1 ]; then
    CORE_JSON_MODE=1 core_envelope 1 CORE-ENV-000 \
      "{\"deploy_root\":\"$(core_json_escape "$root")\"}" core.env
    return $?
  fi
  printf 'deploy_root=%s\n' "$root"
  return 0
}

net_check() { # <host> <port> [--timeout-s N] [--json]（语义层：不通/超时归并 CORE-NET-001）
  local host="${1:-}" port="${2:-}"
  if [ $# -ge 2 ]; then shift 2; fi
  local to="2" json=0
  while [ $# -gt 0 ]; do
    case $1 in
      --timeout-s) to=$2; shift 2 ;;
      --json)      json=1; shift ;;
      *) shift ;;
    esac
  done
  if [ -z "$host" ] || [ -z "$port" ]; then
    core_fail CORE-NET-001 "目标参数缺失"
    return $?
  fi
  local rc
  util_probe_tcp "$host" "$port" --timeout-s "$to"
  rc=$?
  if [ "$rc" -eq 0 ]; then
    core_emit_event INFO core.net - "目标可达: $host:$port"
    if [ "$json" = 1 ]; then
      CORE_JSON_MODE=1 core_envelope 1 CORE-NET-000 \
        "{\"host\":\"$(core_json_escape "$host")\",\"port\":$port,\"reachable\":true}" core.net
      return $?
    fi
    printf 'host=%s\nport=%s\nreachable=true\n' "$host" "$port"
    return 0
  fi
  core_fail CORE-NET-001 "目标不可达: $host:$port"
  return $?
}
