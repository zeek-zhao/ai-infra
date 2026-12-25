# features/steps/core.bash —— BDD 步骤实现（bats 驱动；conformance 以桩 run/fail 复用同一份）
#
# 约定：
#   - 本文件在 bash 下加载（bats 即 bash）；被测实现在 common/core/
#     （sh 经 cli.sh 以 /bin/sh=dash 执行，py 经 core.py 以 python3 执行）。
#   - run/fail 由 bats 提供；conformance 桩提供同名语义。
#   - 每次被测调用经 core_call 记录四元组（exit/code/stdout_keys/stderr）到 calls.log，
#     供 scripts/conformance.sh 做 sh/py 一致性比对。
#   - RUN_AS=nobody 时经 setpriv 降权执行（触发权限类失败路径）。
#   - 故障注入：FAULT_ENV 传 CORE_FAULT_CHMOD=1 / CORE_FAULT_RENAME_EXDEV=1，
#     触达契约声明但常规环境不可达的失败分支（sh/py 同协议）。

CORE_ROOT=${CORE_ROOT:?CORE_ROOT 未设置}
CORE_IMPL=${CORE_IMPL:-sh}
export CORE_IMPL

# fail —— 断言失败统一出口（bats-support 语义；bats-core 1.11.1/1.13 运行时不内置，此处补齐）
fail() {
  if [ "$#" -gt 0 ]; then printf '%s\n' "$*" >&2; fi
  return 1
}

# ── 生命周期 ──────────────────────────────────────────────────────
core_setup() {
  CORE_SCENARIO=${BATS_TEST_NAME:-conformance}
  CORE_STATE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/core-state.XXXXXX")
  export CORE_STATE_DIR
  mkdir -p "$CORE_STATE_DIR/fixtures"
  chmod 0777 "$CORE_STATE_DIR" "$CORE_STATE_DIR/fixtures"
  : > "$CORE_STATE_DIR/calls.log"
  chmod 0666 "$CORE_STATE_DIR/calls.log"
  RUN_AS=""; FAULT_ENV=""; STDIN_PAYLOAD=""; LISTEN_PORT=""; LISTEN_PID=""
  core_retry_target=""
  core_fixtures_init
  core_state_ready_files
  LAST_STATUS=""; LAST_STDOUT=""; LAST_STDERR=""; LAST_CODE="-"
}

core_teardown() {
  [ -n "${SKIP_TEARDOWN:-}" ] && { echo "[dbg] teardown skip（保留现场）"; return; }
  if [ -n "${LISTEN_PID:-}" ]; then kill "$LISTEN_PID" 2>/dev/null; fi
  unset RUN_AS FAULT_ENV STDIN_PAYLOAD AI_INFRA_TEST_TOKEN DEPLOY_ROOT
  if [ -n "${CORE_STATE_DIR:-}" ]; then rm -rf "$CORE_STATE_DIR"; fi
}

# 固定夹具：root 只读目录、他人属主文件、前缀临时文件集
core_state_ready_files() {
  # 事件流等状态文件对降权场景可追加（0666），避免 nobody 写入被拒
  local f
  for f in events.log captures.tsv ranges.tsv; do
    [ -e "$CORE_STATE_DIR/$f" ] || : > "$CORE_STATE_DIR/$f"
    chmod 0666 "$CORE_STATE_DIR/$f"
  done
}

core_fixtures_init() {
  local fx="$CORE_STATE_DIR/fixtures"
  mkdir -p "$fx/locked" "$fx/exist555" "$fx/clen" "$fx/tree" "$fx/tree2"
  chmod 0555 "$fx/locked" "$fx/exist555"
  : > "$fx/tree/f1"; : > "$fx/tree/f2"
  chown 65534:65534 "$fx/tree/f1" "$fx/tree/f2" "$fx/tree" "$fx/tree2"
  : > "$fx/sec1.txt"; chmod 0600 "$fx/sec1.txt"
  : > "$fx/sec2.txt"; chmod 0644 "$fx/sec2.txt"
  : > "$fx/sec3.txt"; chmod 0600 "$fx/sec3.txt"; chown 65534:65534 "$fx/sec3.txt"
  : > "$fx/clen/tmpdemo-a"; : > "$fx/clen/tmpdemo-b"; : > "$fx/clen/keep.txt"
}

core_fixpath() {
  case $1 in
    /*) printf '%s' "$1" ;;
    *) printf '%s/%s' "$CORE_STATE_DIR/fixtures" "$1" ;;
  esac
}

# ── 被测调用与四元组记录 ─────────────────────────────────────────
core_call() {
  local f=$1; shift
  local -a pre=(env CORE_STATE_DIR="$CORE_STATE_DIR" LANG=C.UTF-8)
  if [ "${RUN_AS:-}" = "nobody" ]; then
    pre=(setpriv --reuid 65534 --regid 65534 --clear-groups "${pre[@]}")
  fi
  local payload=${STDIN_PAYLOAD-}
  local payload_set=0
  case ${STDIN_PAYLOAD+set} in set) payload_set=1 ;; esac
  STDIN_PAYLOAD=""
  local payload_file=""
  local redir=""
  if [ "$payload_set" = 1 ]; then
    # 已显式设置（含空串）→ 一律经文件重定向，空值=空标准输入，保证双实现输入确定
    payload_file="$CORE_STATE_DIR/stdin.payload"
    printf '%s' "$payload" > "$payload_file"
    redir="$payload_file"
  fi
  if [ "$CORE_IMPL" = py ]; then
    if [ -n "$payload_file" ]; then
      run --separate-stderr "${pre[@]}" $FAULT_ENV python3 "$CORE_ROOT/common/core/core.py" "$f" "$@" < "$redir"
    else
      run --separate-stderr "${pre[@]}" $FAULT_ENV python3 "$CORE_ROOT/common/core/core.py" "$f" "$@"
    fi
  else
    if [ -n "$payload_file" ]; then
      run --separate-stderr "${pre[@]}" $FAULT_ENV /bin/sh "$CORE_ROOT/common/core/cli.sh" "$f" "$@" < "$redir"
    else
      run --separate-stderr "${pre[@]}" $FAULT_ENV /bin/sh "$CORE_ROOT/common/core/cli.sh" "$f" "$@"
    fi
  fi
  if [ -n "$payload_file" ]; then
    rm -f "$payload_file"
  fi
  core_record "$f"
}

core_record() {
  LAST_STATUS=$status
  LAST_STDOUT=$output
  LAST_STDERR=$stderr
  LAST_CODE=$(printf '%s\n' "$LAST_STDERR" | grep -o 'code=[A-Z][A-Z0-9-]*' | tail -n 1 | cut -d= -f2)
  [ -n "$LAST_CODE" ] || LAST_CODE="-"
  local keys stderr_flag
  case $LAST_STDOUT in
    \{*) keys="json:code,json:data,json:errors,json:meta,json:ok,json:warnings" ;;
    *) keys=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' | sort -u | paste -sd, -) ;;
  esac
  [ -n "$keys" ] || keys="-"
  stderr_flag=0
  [ -n "$LAST_STDERR" ] && stderr_flag=1
  LAST_KEYS=$keys
  printf 'func=%s exit=%s code=%s keys=%s stderr=%s\n' \
    "$1" "$LAST_STATUS" "$LAST_CODE" "$keys" "$stderr_flag" >> "$CORE_STATE_DIR/calls.log"
}

# ── 步骤派发：按 Gherkin 行最长词前缀匹配 step_<kw>_<...> ─────────
step_dispatch() {
  local line=$1
  local kw=${line%% *}
  local text=${line#* }
  local cand fname="" rest="$text" p norm
  while [ -n "$rest" ]; do
    norm=$(printf '%s' "$rest" | sed 's/[[:space:]]\+/_/g')
    for p in step_then_ step_when_ step_given_ step_and_ step_but_; do
      cand="$p$norm"
      if declare -F -- "$cand" >/dev/null 2>&1; then fname=$cand; break 2; fi
    done
    case $rest in
      *\ *) rest=${rest% *} ;;
      *) rest="" ;;
    esac
  done
  if [ -z "$fname" ]; then
    fail "未实现的步骤: $line"
    return
  fi
  local total pw
  set -f
  # shellcheck disable=SC2086
  set -- $text
  set +f
  total=$#
  pw=$(printf '%s' "$rest" | wc -w)
  if [ "$pw" -gt 0 ]; then shift "$pw"; fi
  "$fname" "$@"
}

# ── Given ────────────────────────────────────────────────────────
step_given_以_nobody_身份执行() { RUN_AS=nobody; }

step_given_报告已初始化() {
  core_call rpt_init preflight --solution devbox-ssh --host zk-01
  [ "$LAST_STATUS" = 0 ] || fail "前置 rpt_init 失败: $LAST_STDERR"
}
step_given_报告含两条通过项() {
  step_given_报告已初始化
  core_call rpt_item PF-01 守护进程可达 PASS --detail docker info 正常
  [ "$LAST_STATUS" = 0 ] || fail "前置 rpt_item 失败: $LAST_STDERR"
  core_call rpt_item PF-02 磁盘余量充足 PASS
  [ "$LAST_STATUS" = 0 ] || fail "前置 rpt_item 失败: $LAST_STDERR"
}
step_given_报告含通过项与失败项() {
  step_given_报告已初始化
  core_call rpt_item PF-01 守护进程可达 PASS
  [ "$LAST_STATUS" = 0 ] || fail "前置 rpt_item 失败: $LAST_STDERR"
  core_call rpt_item PF-02 端口被占用 FAIL --fix 停用占用进程
  [ "$LAST_STATUS" = 0 ] || fail "前置 rpt_item 失败: $LAST_STDERR"
}
step_given_报告含一条跳过项() {
  step_given_报告已初始化
  core_call rpt_item PF-01 组件检查 SKIP --detail 依赖缺失
  [ "$LAST_STATUS" = 0 ] || fail "前置 rpt_item 失败: $LAST_STDERR"
}
step_given_目录里已有报告文件() {
  step_given_报告含两条通过项
  core_call rpt_write "$CORE_STATE_DIR/report-out"
  [ "$LAST_STATUS" = 0 ] || fail "前置 rpt_write 失败: $LAST_STDERR"
}
step_given_目录里有未知版本的报告文件() {
  mkdir -p "$CORE_STATE_DIR/report-out"
  printf 'schema: report/v2\nkind: preflight\ntrace: t1\nitems: []\n' \
    > "$CORE_STATE_DIR/report-out/report.yaml"
}
step_given_输出目录由_root_建为只读() {
  mkdir -p "$CORE_STATE_DIR/fixtures/readonly-report"
  chmod 0555 "$CORE_STATE_DIR/fixtures/readonly-report"
}
step_given_本机已有一个监听端口() {
  local pf="$CORE_STATE_DIR/listen.port"
  python3 -c "import socket,time; s=socket.socket(); s.bind(('127.0.0.1',0)); s.listen(5); open('$pf','w').write(str(s.getsockname()[1])); time.sleep(600)" &
  LISTEN_PID=$!
  local i=0
  while [ "$i" -lt 50 ] && [ ! -s "$pf" ]; do sleep 0.1; i=$((i+1)); done
  LISTEN_PORT=$(cat "$pf")
  [ -n "$LISTEN_PORT" ] || fail "监听端口未就绪"
}

# ── When：evt ────────────────────────────────────────────────────
step_when_产出一条事件() {
  local level="" msg="" code="" field="" json=0 source="core.test"
  local empty_msg=0 empty_source=0 mode=""
  while [ $# -gt 0 ]; do
    case $1 in
      级别为) level=$2; shift 2 ;;
      消息为) mode=msg; shift ;;
      消息为空) empty_msg=1; mode=msg; shift ;;
      来源为空) empty_source=1; shift ;;
      语义码为) code=$2; shift 2 ;;
      字段为) field=$2; shift 2 ;;
      输出为) json=1; shift 2 ;;
      *) case $mode in msg) msg="${msg:+$msg }$1" ;; esac; shift ;;
    esac
  done
  local -a args=(--level "$level")
  if [ "$empty_source" = 1 ]; then args+=(--source ""); else args+=(--source core.test); fi
  if [ "$empty_msg" = 1 ]; then args+=(--msg ""); else args+=(--msg "$msg"); fi
  [ -n "$code" ] && args+=(--code "$code")
  [ -n "$field" ] && args+=(--field "$field")
  [ "$json" = 1 ] && args+=(--json)
  core_call evt_emit "${args[@]}"
}

core_log_shell() {
  local f=$1; shift
  local msg="" field="" json=0 empty=0 mode=""
  while [ $# -gt 0 ]; do
    case $1 in
      消息为) mode=msg; shift ;;
      消息为空) empty=1; shift ;;
      字段为) field=$2; shift 2 ;;
      输出为) json=1; shift 2 ;;
      *) case $mode in msg) msg="${msg:+$msg }$1" ;; esac; shift ;;
    esac
  done
  if [ "$empty" = 1 ]; then
    core_call "$f" --msg ""
  else
    local -a args=(--msg "$msg")
    [ -n "$field" ] && args+=(--field "$field")
    [ "$json" = 1 ] && args+=(--json)
    core_call "$f" "${args[@]}"
  fi
}
step_when_以_info_壳记录()   { core_log_shell log_info "$@"; }
step_when_以_warn_壳记录()   { core_log_shell log_warn "$@"; }
step_when_以_error_壳记录()  { core_log_shell log_error "$@"; }
step_when_以_debug_壳记录()  { core_log_shell log_debug "$@"; }

step_when_设置追踪标识为() {
  if [ "$1" = "自动" ]; then core_call evt_set_trace; else core_call evt_set_trace "$1"; fi
}
step_when_开始捕获检查项() { core_call evt_capture_begin "$1"; }
step_when_结束捕获检查项() { core_call evt_capture_end "$1"; }

# ── When：report ─────────────────────────────────────────────────
step_when_初始化报告() {
  local kind="" sol="" host="" missing=0
  while [ $# -gt 0 ]; do
    case $1 in
      类型为) kind=$2; shift 2 ;;
      方案为) sol=$2; shift 2 ;;
      主机为) host=$2; shift 2 ;;
      缺少目标) missing=1; shift ;;
      *) shift ;;
    esac
  done
  local -a args=("$kind")
  if [ "$missing" != 1 ]; then args+=(--solution "$sol" --host "$host"); fi
  core_call rpt_init "${args[@]}"
}
step_when_追加检查项() {
  local id=$1; shift
  local name="" st="" fix="" detail="" has_fix=0 mode=""
  while [ $# -gt 0 ]; do
    case $1 in
      名称) mode=name; shift ;;
      结果) mode=st; shift ;;
      修复为) mode=fix; has_fix=1; shift ;;
      修复缺失) has_fix=1; fix=""; shift ;;
      *) case $mode in
           name) name="${name:+$name }$1" ;;
           st) st=$1 ;;
           fix) fix="${fix:+$fix }$1" ;;
         esac; shift ;;
    esac
  done
  local -a args=("$id" "$name" "$st")
  [ "$has_fix" = 1 ] && args+=(--fix "$fix")
  [ -n "$detail" ] && args+=(--detail "$detail")
  core_call rpt_item "${args[@]}"
}
step_when_收尾计算判定()         { core_call rpt_finish; }
step_when_写出报告到目录()       { core_call rpt_write "$CORE_STATE_DIR/report-out2"; }
step_when_写出报告到只读目录()   { core_call rpt_write "$CORE_STATE_DIR/fixtures/readonly-report"; }
step_when_重新渲染报告为_Markdown() { core_call rpt_render_md "$CORE_STATE_DIR/report-out/report.yaml"; }

# ── When：fs ─────────────────────────────────────────────────────
core_atomic() {
  local fault=$1; shift
  local path="" content="" mode="" owner=""
  while [ $# -gt 0 ]; do
    case $1 in
      路径为) path=$2; shift 2 ;;
      内容为) content=$2; shift 2 ;;
      权限为) mode=$2; shift 2 ;;
      属主为) owner=$2; shift 2 ;;
      *) shift ;;
    esac
  done
  local -a args=("$CORE_STATE_DIR/fixtures/$path")
  [ -n "$mode" ] && args+=(--mode "$mode")
  [ -n "$owner" ] && args+=(--owner "$owner")
  STDIN_PAYLOAD=$content
  FAULT_ENV=$fault
  core_call fs_write_atomic "${args[@]}"
  FAULT_ENV=""
}
step_when_原子写入文件()           { core_atomic "" "$@"; }
step_when_注入权限故障后原子写入() { core_atomic CORE_FAULT_CHMOD=1 "$@"; }
step_when_注入跨盘故障后原子写入() { core_atomic CORE_FAULT_RENAME_EXDEV=1 "$@"; }

step_when_幂等创建目录() {
  local path="" mode=""
  while [ $# -gt 0 ]; do
    case $1 in
      路径为) path=$2; shift 2 ;;
      权限为) mode=$2; shift 2 ;;
      *) shift ;;
    esac
  done
  core_call fs_ensure_dir "$CORE_STATE_DIR/fixtures/$path" --mode "$mode"
}
step_when_递归变更属主() {
  local path="" owner=""
  while [ $# -gt 0 ]; do
    case $1 in
      路径为) path=$2; shift 2 ;;
      属主为) owner=$2; shift 2 ;;
      *) shift ;;
    esac
  done
  core_call fs_chown_recursive "$CORE_STATE_DIR/fixtures/$path" "$owner"
}
step_when_校验凭据文件() {
  local path="" expect="" use_cur=0
  while [ $# -gt 0 ]; do
    case $1 in
      路径为) path=$2; shift 2 ;;
      属主期望为当前用户) use_cur=1; shift ;;
      属主期望为) expect=$2; shift 2 ;;
      *) shift ;;
    esac
  done
  if [ "$use_cur" = 1 ]; then
    core_call fs_check_secure "$CORE_STATE_DIR/fixtures/$path"
  else
    core_call fs_check_secure "$CORE_STATE_DIR/fixtures/$path" --expect-owner "$expect"
  fi
}
step_when_清理前缀为() {
  local prefix=$1; shift
  local dir=""
  while [ $# -gt 0 ]; do
    case $1 in
      目录为) dir=$2; shift 2 ;;
      *) shift ;;
    esac
  done
  core_call fs_temp_cleanup "$CORE_STATE_DIR/fixtures/$dir" "$prefix"
}

# ── When：util / time / version ──────────────────────────────────
core_blackhole_ip() {
  local ip
  ip=$(hostname -i 2>/dev/null | awk '{print $1}')
  [ -n "$ip" ] || ip="127.0.0.1"
  printf '%s.250' "${ip%.*}"
}
step_when_探测端口() {
  local host="127.0.0.1" port="${LISTEN_PORT:-9}" to="" mode=""
  while [ $# -gt 0 ]; do
    case $1 in
      地址为) mode=host; shift ;;
      端口为) mode=port; shift ;;
      超时为) to=$2; shift 2 ;;
      *) case $mode in
           host) if [ "$1" = "黑洞地址" ]; then host=$(core_blackhole_ip); else host=$1; fi ;;
           port) port=$1 ;;
         esac; shift ;;
    esac
  done
  local -a args=("$host" "$port")
  [ -n "$to" ] && args+=(--timeout-s "$to")
  core_call util_probe_tcp "${args[@]}"
}
step_when_查询磁盘可用空间() {
  local p=""
  while [ $# -gt 0 ]; do
    case $1 in 路径为) p=$2; shift 2 ;; *) shift ;; esac
  done
  [ "$p" = "tmp" ] && p=/tmp
  core_call util_disk_free "$p"
}
step_when_查询当前时刻() { core_call time_now_iso; }
step_when_比较版本()     { core_call ver_compare "$1" "$3"; }
step_when_解析版本() {
  local v=$1; shift
  local json=0
  while [ $# -gt 0 ]; do
    case $1 in 输出为) json=1; shift 2 ;; *) shift ;; esac
  done
  local -a args=("$v")
  [ "$json" = 1 ] && args+=(--json)
  core_call ver_parse "${args[@]}"
}

# ── Then：通用断言 ───────────────────────────────────────────────
step_then_退出码为() {
  [ "$LAST_STATUS" = "$1" ] || fail "退出码: 期望 $1 实际 $LAST_STATUS（stderr: $LAST_STDERR）"
}
step_then_语义码为() {
  [ "$LAST_CODE" = "$1" ] || fail "语义码: 期望 $1 实际 $LAST_CODE（stderr: $LAST_STDERR）"
}
step_then_无语义码() {
  [ "$LAST_CODE" = "-" ] || fail "不应有语义码，实际 $LAST_CODE"
}
step_then_stdout_为空() {
  [ -z "$LAST_STDOUT" ] || fail "stdout 应为空，实际: $LAST_STDOUT"
}
step_then_stdout_非空() {
  [ -n "$LAST_STDOUT" ] || fail "stdout 应非空"
}
step_then_事件日志写在_stderr() {
  [ -n "$LAST_STDERR" ] || fail "stderr 应含事件日志"
}
step_then_事件级别为() {
  printf '%s' "$LAST_STDERR" | grep -q "level=$1 " || fail "事件级别: 期望 $1（stderr: $LAST_STDERR）"
}
step_then_事件语义码为() {
  printf '%s' "$LAST_STDERR" | grep -q "code=$1 " || fail "事件语义码: 期望 $1（stderr: $LAST_STDERR）"
}
step_then_日志含追踪标识() {
  printf '%s' "$LAST_STDERR" | grep -q "trace=$1 " || fail "日志应含 trace=$1（stderr: $LAST_STDERR）"
}
step_then_日志字段已打码() {
  # $1=键为 $2=字段名
  printf '%s' "$LAST_STDERR" | grep -q "$2=\*\*\*" || fail "字段 $2 未打码（stderr: $LAST_STDERR）"
}
step_then_日志不含明文() {
  if printf '%s' "$LAST_STDERR" | grep -qF -- "$1"; then
    fail "明文泄漏到日志: $1"
  fi
}
step_then_输出含键() {
  # 键集合比较（两侧按字典序归一，不依赖场景书写顺序）
  local want
  want=$(printf '%s' "$1" | tr ',' '\n' | sort | paste -sd, -)
  [ "$LAST_KEYS" = "$want" ] || fail "stdout 键集: 期望 [$want] 实际 [$LAST_KEYS]"
}
step_then_输出为带时区的_ISO8601() {
  local v
  v=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^ts=//p' | head -n 1)
  printf '%s' "$v" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$' \
    || fail "非 ISO8601 带时区: ${v:-<空>}"
}
step_then_区间至少含一条事件() {
  local from to
  from=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^from=//p' | head -n 1)
  to=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^to=//p' | head -n 1)
  case "$from$to" in
    ''|*[!0-9]*) fail "from/to 非整数: from=$from to=$to" ;;
    *) [ "$to" -gt "$from" ] || fail "区间应至少含一条事件: from=$from to=$to" ;;
  esac
}
step_then_三份报告文件已生成() {
  local d="$CORE_STATE_DIR/report-out2" f
  for f in report.yaml report.json report.md; do
    [ -s "$d/$f" ] || fail "报告缺失或为空: $d/$f"
  done
}
step_then_文件权限为() {
  local path; path=$(core_fixpath "$3")
  local m; m=$(stat -c '%a' "$path")
  [ "$m" = "$(printf '%o' "0$1")" ] || fail "权限: 期望 $1 实际 $m（$path）"
}
step_then_目录权限为() {
  local path; path=$(core_fixpath "$3")
  local m; m=$(stat -c '%a' "$path")
  [ "$m" = "$(printf '%o' "0$1")" ] || fail "目录权限: 期望 $1 实际 $m（$path）"
}
step_then_文件内容为() {
  # $1=期望内容 $2=路径为 $3=夹具相对路径
  local path; path=$(core_fixpath "$3")
  local actual
  actual=$(cat "$path" 2>/dev/null | head -c 200)
  printf '%s' "$1" | cmp -s - "$path" || fail "文件内容不符: $path（期望 $1 实际 ${actual:-<空>}）"
}
step_then_文件属主为() {
  local path; path=$(core_fixpath "$3")
  local o; o=$(stat -c '%U:%G' "$path")
  [ "$o" = "$1" ] || fail "属主: 期望 $1 实际 $o（$path）"
}

# ── Then：按输出键的具体断言（词前缀精确匹配） ───────────────────
core_assert_kv() {
  local v
  v=$(printf '%s\n' "$LAST_STDOUT" | sed -n "s/^$1=//p" | head -n 1)
  [ "$v" = "$2" ] || fail "键 $1: 期望 $2 实际 ${v:-<空>}"
}
step_then_输出键_verdict_值为()     { core_assert_kv verdict "$1"; }
step_then_输出键_compare_值为()     { core_assert_kv compare "$1"; }
step_then_输出键_removed_值为()     { core_assert_kv removed "$1"; }
step_then_输出键_reachable_值为()   { core_assert_kv reachable "$1"; }
step_then_输出键_version_值为()     { core_assert_kv version "$1"; }
step_then_输出键_free_mb_值为正整数() {
  local v
  v=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^free_mb=//p' | head -n 1)
  case $v in
    ''|*[!0-9]*) fail "free_mb 应为正整数，实际 ${v:-<空>}" ;;
    *) [ "$v" -gt 0 ] || fail "free_mb 应大于 0，实际 $v" ;;
  esac
}
step_then_输出含键_trace() { step_then_输出含键 "trace"; }

# ── Given：auth（步骤 3，临时目录夹具 + 虚构值）───────────────────
step_given_环境变量中已有凭据() { export AI_INFRA_TEST_TOKEN=tok-env-12345678; }
step_given_环境变量中无凭据()   { unset AI_INFRA_TEST_TOKEN || true; }
step_given_凭据文件已写入合法值() {
  printf 'tok-file-12345678\n' > "$CORE_STATE_DIR/fixtures/token.file"
  chmod 0600 "$CORE_STATE_DIR/fixtures/token.file"
}
step_given_凭据文件已写入带回车换行的值() {
  printf 'tok-file-12345678\r\n' > "$CORE_STATE_DIR/fixtures/token-crlf.file"
  chmod 0600 "$CORE_STATE_DIR/fixtures/token-crlf.file"
}
step_given_一个立即成功的任务()         { core_retry_target=1; }
step_given_一个第二次尝试才成功的任务() { core_retry_target=2; }
step_given_一个注定失败的任务()         { core_retry_target=999; }

# ── When：auth（token_*，步骤 3）──────────────────────────────────
step_when_从环境变量读取凭据() {
  local json=0
  [ "${1:-}" = 输出为 ] && json=1
  if [ "$json" = 1 ]; then
    core_call token_get AI_INFRA_TEST_TOKEN --source env --json
  else
    core_call token_get AI_INFRA_TEST_TOKEN --source env
  fi
}
step_when_从文件读回凭据() {
  local file="token-crlf.file"
  if [ "${1:-}" = 文件为 ]; then file=$2; fi
  core_call token_get AI_INFRA_TEST_TOKEN --file "$CORE_STATE_DIR/fixtures/$file" --source file
}
step_when_自动读取凭据() {
  core_call token_get AI_INFRA_TEST_TOKEN --file "$CORE_STATE_DIR/fixtures/token.file" --source auto
}
step_when_读取缺失的凭据() {
  core_call token_get AI_INFRA_TEST_TOKEN --file "$CORE_STATE_DIR/fixtures/missing.token" --source auto
}
step_when_写入凭据到文件() {
  local file="$2" value="$4"
  STDIN_PAYLOAD=$value
  core_call token_set "$CORE_STATE_DIR/fixtures/$file"
}
step_when_注入权限故障后写入凭据到文件() {
  local file="$2" value="$4"
  STDIN_PAYLOAD=$value
  FAULT_ENV=CORE_FAULT_CHMOD=1
  core_call token_set "$CORE_STATE_DIR/fixtures/$file"
  FAULT_ENV=""
}
step_when_校验凭据值() {
  local value="" min="" mode=""
  while [ $# -gt 0 ]; do
    case $1 in
      值为空) mode=empty; shift ;;
      值为)   mode=v; shift ;;
      最短为) min=$2; shift 2 ;;
      *) case $mode in v) value="${value:+$value }$1" ;; esac; shift ;;
    esac
  done
  [ "$mode" = empty ] && value=""
  STDIN_PAYLOAD=$value
  if [ -n "$min" ]; then
    core_call token_validate --min-length "$min"
  else
    core_call token_validate
  fi
}
step_when_脱敏凭据值() {
  STDIN_PAYLOAD=$2
  core_call token_mask
}
step_when_删除凭据文件() {
  local force=0 file="token.file"
  while [ $# -gt 0 ]; do
    case $1 in
      已确认) force=1; shift ;;
      文件为) file=$2; shift 2 ;;
      *) shift ;;
    esac
  done
  if [ "$force" = 1 ]; then
    core_call token_delete "$CORE_STATE_DIR/fixtures/$file" --force
  else
    core_call token_delete "$CORE_STATE_DIR/fixtures/$file"
  fi
}

# ── When：util / time（步骤 3）────────────────────────────────────
step_when_生成随机串() {
  local len="" charset=""
  while [ $# -gt 0 ]; do
    case $1 in
      长度为)   len=$2; shift 2 ;;
      字符集为) charset=$2; shift 2 ;;
      *) shift ;;
    esac
  done
  if [ "$charset" = 十六进制 ]; then
    core_call util_rand --len "$len" --charset 0-9a-f
  elif [ -n "$len" ]; then
    core_call util_rand --len "$len"
  else
    core_call util_rand
  fi
}
step_when_注入随机源故障后生成随机串() {
  FAULT_ENV=CORE_FAULT_URANDOM=1
  core_call util_rand --len 8
  FAULT_ENV=""
}
step_when_净化字符串() {
  local value="" pattern=""
  while [ $# -gt 0 ]; do
    case $1 in
      值为)   value=$2; shift 2 ;;
      模式为) pattern=$2; shift 2 ;;
      *) shift ;;
    esac
  done
  if [ -n "$pattern" ]; then
    core_call util_sanitize "$value" --pattern "$pattern"
  else
    core_call util_sanitize "$value"
  fi
}
step_when_重试任务() {
  local max="3" target=${core_retry_target:-1}
  while [ $# -gt 0 ]; do
    case $1 in 上限为) max=$2; shift 2 ;; *) shift ;; esac
  done
  local script
  script=$(printf 'n=$(cat "$CORE_STATE_DIR/attempts" 2>/dev/null || printf 0); n=$((n+1)); printf %%s "$n" > "$CORE_STATE_DIR/attempts"; [ "$n" -ge %d ]' "$target")
  core_call util_retry --max "$max" --delay-s 0 -- sh -c "$script"
}
step_when_转换时间为时间戳() {
  core_call time_to_epoch "$*"
}
step_when_换算可读时长() {
  core_call time_humanize "$1"
}

# ── When：confirm（步骤 4）────────────────────────────────────────
step_when_请求确认() {
  local yes=0 json=0
  while [ $# -gt 0 ]; do
    case $1 in
      已带确认参数) yes=1; shift ;;
      输出为)       json=1; shift ;;
      *) shift ;;
    esac
  done
  local -a args=(confirm_or_exit 删除数据卷)
  [ "$yes" = 1 ] && args+=(--yes)
  [ "$json" = 1 ] && args+=(--json)
  core_call "${args[@]}"
}

# ── Then：步骤 3/4 断言 ───────────────────────────────────────────
step_then_文件不存在() {
  local path; path=$(core_fixpath "$2")
  [ ! -e "$path" ] || fail "文件应不存在: $path"
}
step_then_输出键_value_值为()   { core_assert_kv value "$1"; }
step_then_输出键_value_值为空() { core_assert_kv value ""; }
step_then_输出键_masked_值为()   { core_assert_kv masked "$1"; }
step_then_输出键_epoch_值为()   { core_assert_kv epoch "$1"; }
step_then_输出键_human_值为()   { core_assert_kv human "$1"; }
step_then_输出键_attempts_值为() { core_assert_kv attempts "$1"; }
step_then_输出键_value_长度为() {
  # $1=长度 $2=且仅含<字符集类>（连写词，剥前缀取类）
  local v cls re
  v=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^value=//p' | head -n 1)
  cls=${2#且仅含}
  case $cls in
    字母数字)     re='[A-Za-z0-9]' ;;
    十六进制字符) re='[0-9a-f]' ;;
    *) fail "未知字符集类: ${cls:-<空>}"; return ;;
  esac
  local actual=${#v}
  [ "$actual" = "$1" ] || fail "长度: 期望 $1 实际 $actual"
  printf '%s' "$v" | grep -Eq "^${re}{${1}}\$" || fail "字符集不符（期望 ${cls}）: $v"
}
step_then_共尝试了() {
  local n
  n=$(cat "$CORE_STATE_DIR/attempts" 2>/dev/null || printf 0)
  [ "$n" = "$1" ] || fail "尝试次数: 期望 $1 实际 ${n:-0}"
}

# ── Given / When：lock / env / net（步骤 4）──────────────────────
step_given_已持有同名锁() {
  core_call lock_acquire deploy
  [ "$LAST_STATUS" = 0 ] || fail "前置获取锁失败: $LAST_STDERR"
}
step_given_部署根目录已就绪() {
  mkdir -p "$CORE_STATE_DIR/fixtures/deploy-root"
  chmod 0755 "$CORE_STATE_DIR/fixtures/deploy-root"
}
step_given_部署根目录只读() {
  mkdir -p "$CORE_STATE_DIR/fixtures/readonly-root"
  chmod 0555 "$CORE_STATE_DIR/fixtures/readonly-root"
}
step_given_环境变量已设置部署根() { export DEPLOY_ROOT="$CORE_STATE_DIR/fixtures/deploy-root"; }
step_given_环境变量中无部署根()   { unset DEPLOY_ROOT || true; }

step_when_获取锁() { core_call lock_acquire "${2:-deploy}"; }   # 获取锁 名为 <name>
step_when_释放锁() { core_call lock_release "${2:-deploy}"; }
step_when_校验部署根() {
  local path=""
  while [ $# -gt 0 ]; do
    case $1 in 路径为) path=$2; shift 2 ;; *) shift ;; esac
  done
  if [ -n "$path" ]; then
    core_call env_require --deploy-root "$CORE_STATE_DIR/fixtures/$path"
  else
    core_call env_require
  fi
}
step_when_检查目标可达性() {
  local port="${LISTEN_PORT:-9}"
  while [ $# -gt 0 ]; do
    case $1 in 端口为) port=$2; shift 2 ;; *) shift ;; esac
  done
  core_call net_check 127.0.0.1 "$port"
}

# ── Gherkin 解析（run.sh 生成器与 conformance 共用） ─────────────
# 输出格式：每场景一段：===<feature>::<场景名>，随后 TAG 行与步骤行
gherkin_scenarios() {
  awk -v feature_tag="$1" '
    /^[[:space:]]*@contract/ { tagc++; tags[tagc]=$0; sub(/^[[:space:]]+/, "", tags[tagc]); next }
    /^[[:space:]]*Scenario:[[:space:]]*/ {
      name=$0; sub(/^[[:space:]]*Scenario:[[:space:]]*/, "", name)
      print "===" feature_tag "::" name
      for (i = 1; i <= tagc; i++) print "TAG " tags[i]
      tagc=0; for (i in tags) delete tags[i]
      next
    }
    /^[[:space:]]*(Given|When|Then|And|But)[[:space:]]+/ {
      if (name != "") {
        sub(/^[[:space:]]+/, "")
        print
      }
    }
    /^[[:space:]]*$/ { next }
  ' "$2"
}
