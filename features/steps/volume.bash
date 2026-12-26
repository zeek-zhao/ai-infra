# features/steps/volume.bash —— volume-init 步骤（依赖 steps/core.bash 与 steps/docker.bash 已加载）
#
# 夹具：普通目录模式用 $CORE_STATE_DIR/fixtures/{src,vol} 与 preserve.list
# （setup 即建，含空格路径与子目录 glob）；卷模式复用 steps/docker.bash 的
# 标签卷夹具（teardown 按标签过滤清理，红线合规）。
# 被测入口：common/docker/volume-init/cli.sh（shell 权威单实现）。

VI_PLAN_OUT=""
VI_APPLY_OUT=""
VI_RESOLVE_OUT=""

vi_fx_src() { printf '%s/fixtures/src' "$CORE_STATE_DIR"; }
vi_fx_vol() { printf '%s/fixtures/vol' "$CORE_STATE_DIR"; }
vi_fx_list() { printf '%s/fixtures/preserve.list' "$CORE_STATE_DIR"; }

volume_fixtures_init() {
  local base="$CORE_STATE_DIR/fixtures"
  rm -rf "$base/src" "$base/vol"
  mkdir -p "$base/src/bin" "$base/src/config" "$base/src/my dir" "$base/src/space dir" \
           "$base/vol/my dir" "$base/vol/space dir" "$base/vol/config"
  # 内容文件一律无尾换行（断言按字节精确比对）
  printf '%s' 'seed-app'        > "$base/src/app.conf"
  printf '%s' 'seed-tool'       > "$base/src/bin/tool"
  printf '%s' 'seed-a'          > "$base/src/config/a.json"
  printf '%s' 'seed-b'          > "$base/src/config/b.ini"
  printf '%s' 'seed-space'      > "$base/src/my dir/my file.txt"
  printf '%s' 'seed-space-conf' > "$base/src/space dir/space file.conf"
  printf '%s' 'user-old-app'    > "$base/vol/app.conf"
  printf '%s' 'user-a'          > "$base/vol/config/a.json"
  printf '%s' 'user-old-space'  > "$base/vol/my dir/my file.txt"
  printf '%s' 'user-space-conf' > "$base/vol/space dir/space file.conf"
  printf '# 注释行\napp.conf\n\nspace dir/*.conf\n' > "$base/preserve.list"
}

volume_setup() {
  docker_setup
  volume_fixtures_init
  VI_PLAN_OUT=""; VI_APPLY_OUT=""; VI_RESOLVE_OUT=""
}

volume_teardown() {
  docker_teardown
}

# ── 被测调用（volume-init 入口；记录复用 core_record 供断言取值）──
volume_call() {
  local f=$1; shift
  local -a pre=(env CORE_STATE_DIR="$CORE_STATE_DIR" LANG=C.UTF-8)
  local payload_set=0
  case ${STDIN_PAYLOAD+set} in set) payload_set=1 ;; esac
  local payload=${STDIN_PAYLOAD-}
  STDIN_PAYLOAD=""
  local payload_file=""
  local redir=""
  if [ "$payload_set" = 1 ]; then
    payload_file="$CORE_STATE_DIR/stdin.payload"
    printf '%s' "$payload" > "$payload_file"
    redir="$payload_file"
  fi
  if [ -n "$payload_file" ]; then
    run --separate-stderr "${pre[@]}" $FAULT_ENV /bin/sh "$CORE_ROOT/common/docker/volume-init/cli.sh" "$f" "$@" < "$redir"
  else
    run --separate-stderr "${pre[@]}" $FAULT_ENV /bin/sh "$CORE_ROOT/common/docker/volume-init/cli.sh" "$f" "$@"
  fi
  if [ -n "$payload_file" ]; then rm -f "$payload_file"; fi
  core_record "$f"
}

# ── When：plan / apply / resolve ─────────────────────────────────
step_when_生成计划_只读() {
  volume_call vi_plan "$(vi_fx_src)" "$(vi_fx_vol)" --preserve-file "$(vi_fx_list)" --dry-run
  VI_PLAN_OUT=$LAST_STDOUT
}

step_when_生成计划_源缺失() {
  volume_call vi_plan "$CORE_STATE_DIR/missing-src" "$(vi_fx_vol)" --preserve-file "$(vi_fx_list)"
}

step_when_生成计划_清单缺失() {
  volume_call vi_plan "$(vi_fx_src)" "$(vi_fx_vol)" --preserve-file "$CORE_STATE_DIR/missing.list"
}

step_when_执行初始化() {
  volume_call vi_apply "$(vi_fx_src)" "$(vi_fx_vol)" --preserve-file "$(vi_fx_list)"
  VI_APPLY_OUT=$LAST_STDOUT
}

step_when_再次执行初始化() {
  step_when_执行初始化
}

step_when_执行初始化_源缺失() {
  volume_call vi_apply "$CORE_STATE_DIR/missing-src" "$(vi_fx_vol)" --preserve-file "$(vi_fx_list)"
  VI_APPLY_OUT=$LAST_STDOUT
}

step_when_执行初始化_清单缺失() {
  volume_call vi_apply "$(vi_fx_src)" "$(vi_fx_vol)" --preserve-file "$CORE_STATE_DIR/missing.list"
  VI_APPLY_OUT=$LAST_STDOUT
}

step_when_解析保留清单() {
  volume_call vi_preserve_resolve "$(vi_fx_list)" "$(vi_fx_vol)"
  VI_RESOLVE_OUT=$LAST_STDOUT
}

step_when_解析保留清单_清单缺失() {
  volume_call vi_preserve_resolve "$CORE_STATE_DIR/missing.list" "$(vi_fx_vol)"
  VI_RESOLVE_OUT=$LAST_STDOUT
}

step_when_卷模式执行初始化() {
  # 卷为 无标签卷|不匹配卷 [带接管] [已确认]
  local vol="" takeover=0 yes=0 mode=""
  while [ $# -gt 0 ]; do
    case $1 in
      卷为)   mode=vol; shift ;;
      带接管) takeover=1; shift ;;
      已确认) yes=1; shift ;;
      *) case $mode in vol) vol=$1 ;; esac; shift ;;
    esac
  done
  case $vol in
    无标签卷)   vol="dk-t-$DOCKER_TAG-nolabel" ;;
    不匹配卷)   vol="dk-t-$DOCKER_TAG-wrong" ;;
  esac
  local -a args=("$(vi_fx_src)" --volume "$vol" --solution devbox-ssh)
  [ "$takeover" = 1 ] && args+=(--take-over)
  [ "$yes" = 1 ] && args+=(--yes)
  volume_call vi_apply "${args[@]}"
  VI_APPLY_OUT=$LAST_STDOUT
}

# ── Then：volume-init 断言 ───────────────────────────────────────
step_then_计划与行为记录逐行一致() {
  if [ "$VI_PLAN_OUT" != "$VI_APPLY_OUT" ]; then
    fail "计划与行为记录不一致
--- 计划 ---
$VI_PLAN_OUT
--- 行为记录 ---
$VI_APPLY_OUT"
  fi
}

step_then_行为记录动作() {
  # 行为记录动作 <copy|preserve|skip> 共 <N> 行（grep 零匹配退码 1，须 || true 防 set -e）
  local n
  n=$(printf '%s\n' "$VI_APPLY_OUT" | grep -c "^$1" || true)
  [ "$n" = "$3" ] || fail "行为记录 $1: 期望 $3 行 实际 $n（$VI_APPLY_OUT）"
}

step_then_计划动作() {
  local n
  n=$(printf '%s\n' "$VI_PLAN_OUT" | grep -c "^$1" || true)
  [ "$n" = "$3" ] || fail "计划 $1: 期望 $3 行 实际 $n（$VI_PLAN_OUT）"
}

step_then_记录含路径() {
  printf '%s' "$VI_APPLY_OUT" | grep -qF -- "$*" || fail "行为记录应含路径: $*（$VI_APPLY_OUT）"
}

step_then_计划含路径() {
  printf '%s' "$VI_PLAN_OUT" | grep -qF -- "$*" || fail "计划应含路径: $*（$VI_PLAN_OUT）"
}

step_then_卷文件内容为() {
  # 卷文件内容为 <内容> 于 <相对路径词...>（空格路径按词拼回）
  local content=$1
  shift 2
  local rel="$*"
  local p="$CORE_STATE_DIR/fixtures/vol/$rel"
  printf '%s' "$content" | cmp -s - "$p" || fail "卷文件内容不符: $p（期望 $content，实际 $(cat "$p" 2>/dev/null | head -c 100)）"
}

step_then_解析命中行() {
  # 解析命中行 共 <N> 行（grep 零匹配退码 1，须 || true 防 set -e）
  local n
  n=$(printf '%s\n' "$VI_RESOLVE_OUT" | grep -c . || true)
  [ "$n" = "$2" ] || fail "解析命中: 期望 $2 行 实际 $n（$VI_RESOLVE_OUT）"
}

step_then_解析命中含() {
  printf '%s' "$VI_RESOLVE_OUT" | grep -qF -- "$1" || fail "解析命中应含: $1（$VI_RESOLVE_OUT）"
}
