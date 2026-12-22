# features/steps/render-backup.bash —— render / backup 步骤（依赖 steps/core.bash 已加载）
#
# render 夹具：Caddyfile 入口片段模板 + vars（fixtures/tpl/）。
# backup 夹具：部署根 devbox-ssh/（0600 凭据假值 test-cred-42 + conf/ 子目录，
# fixtures/deploy/）；快照库 fixtures/backups/。
# BACKUP_STAMP 环境变量仅测试注入快照时间戳（实现同协议）。

RB_HOST=""
RENDER_LAST_FILE=""
BACKUP_SNAP=""
LATEST_OUT=""

rb_setup() {
  core_setup
  RB_HOST=$(hostname -s)
  local base="$CORE_STATE_DIR/fixtures"
  mkdir -p "$base/tpl" "$base/deploy/devbox-ssh/conf"
  # render 夹具：Caddy 入口片段（逐行写，避免 printf 多参逐行打印拆行）
  {
    printf '%s\n' '{{SITE}} {'
    printf '\ttls internal\n'
    printf '\treverse_proxy 127.0.0.1:{{PORT}}\n'
    printf '%s\n' '}'
  } > "$base/tpl/caddy.caddy"
  printf 'SITE=home.example.test\nPORT=3000\n' > "$base/tpl/vars.env"
  printf 'PORT=3000\n' > "$base/tpl/missing.env"
  # backup 夹具：0600 凭据假值（无害样例串）+ 子目录
  printf '%s' 'test-cred-42' > "$base/deploy/devbox-ssh/app.conf"
  chmod 0600 "$base/deploy/devbox-ssh/app.conf"
  printf 'key: value\n' > "$base/deploy/devbox-ssh/conf/main.yaml"
  RENDER_LAST_FILE=""; BACKUP_SNAP=""; LATEST_OUT=""
  unset BACKUP_STAMP
}

rb_teardown() {
  unset BACKUP_STAMP
  core_teardown
}

rb_call() { # <layer: render|backup> <fn> [args...]
  local layer=$1 f=$2; shift 2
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
    run --separate-stderr "${pre[@]}" $FAULT_ENV /bin/sh "$CORE_ROOT/common/$layer/cli.sh" "$f" "$@" < "$redir"
  else
    run --separate-stderr "${pre[@]}" $FAULT_ENV /bin/sh "$CORE_ROOT/common/$layer/cli.sh" "$f" "$@"
  fi
  if [ -n "$payload_file" ]; then rm -f "$payload_file"; fi
  core_record "$f"
}

# ── When：render ─────────────────────────────────────────────────
step_when_渲染模板() {
  # [模板为 X] [变量为 Y] 输出为 Z（相对 fixtures/）
  local tpl="caddy.caddy" vars="vars.env" out="out1.caddy"
  while [ $# -gt 0 ]; do
    case $1 in
      模板为) tpl=$2; shift 2 ;;
      变量为) vars=$2; shift 2 ;;
      输出为) out=$2; shift 2 ;;
      *) shift ;;
    esac
  done
  RENDER_LAST_FILE="$CORE_STATE_DIR/fixtures/$out"
  rb_call render rnd_render "$CORE_STATE_DIR/fixtures/tpl/$tpl" "$CORE_STATE_DIR/fixtures/tpl/$vars" "$RENDER_LAST_FILE"
}

step_when_再次渲染() {
  step_when_渲染模板 "$@"
}

# ── When：backup ─────────────────────────────────────────────────
step_when_创建快照() {
  # [方案为 X]（缺省 devbox-ssh）
  local sol="devbox-ssh"
  if [ "${1:-}" = 方案为 ]; then sol=$2; fi
  rb_call backup bak_create "$CORE_STATE_DIR/fixtures/deploy" "$sol" --backup-root "$CORE_STATE_DIR/fixtures/backups"
  BACKUP_SNAP=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^snapshot=//p')
}

step_when_带时间戳创建快照() {
  # 时间为 <YYYYMMDD-HHMMSS>
  BACKUP_STAMP=$2
  export BACKUP_STAMP
  rb_call backup bak_create "$CORE_STATE_DIR/fixtures/deploy" "devbox-ssh" --backup-root "$CORE_STATE_DIR/fixtures/backups"
}

step_when_查最新快照() {
  rb_call backup bak_latest "devbox-ssh" --backup-root "$CORE_STATE_DIR/fixtures/backups"
  LATEST_OUT=$LAST_STDOUT
}

step_when_清空落位目录() {
  rm -rf "$CORE_STATE_DIR/fixtures/target"
  mkdir -p "$CORE_STATE_DIR/fixtures/target"
}

step_when_恢复快照() {
  rb_call backup bak_restore "$BACKUP_SNAP" "$CORE_STATE_DIR/fixtures/target"
}

step_when_篡改快照内文件() {
  printf 'tampered' >> "$BACKUP_SNAP/app.conf"
}

# ── Then：render / backup 断言 ───────────────────────────────────
step_then_两次渲染_byte_一致() {
  cmp -s "$CORE_STATE_DIR/fixtures/out1.caddy" "$CORE_STATE_DIR/fixtures/out2.caddy" \
    || fail "两次渲染输出不一致（$CORE_STATE_DIR/fixtures/out1.caddy vs out2.caddy）"
}

step_then_渲染输出含() {
  grep -qF -- "$*" "$RENDER_LAST_FILE" || fail "渲染输出应含: $*（$RENDER_LAST_FILE）"
}

step_then_渲染输出不含未替换占位() {
  if grep -q '{{' "$RENDER_LAST_FILE"; then
    fail "渲染输出残留未替换占位（$RENDER_LAST_FILE）"
  fi
}

step_then_快照含文件() {
  [ -f "$BACKUP_SNAP/$1" ] || fail "快照缺文件: $BACKUP_SNAP/$1"
}

step_then_快照库份数为() {
  local n
  n=$(ls -1 "$CORE_STATE_DIR/fixtures/backups/devbox-ssh/$RB_HOST" 2>/dev/null | grep -c . || true)
  [ "$n" = "$1" ] || fail "快照库份数: 期望 $1 实际 $n"
}

step_then_快照库不含() {
  [ ! -d "$CORE_STATE_DIR/fixtures/backups/devbox-ssh/$RB_HOST/$1" ] \
    || fail "最旧快照应已删除: $1"
}

step_then_最新快照含() {
  printf '%s' "$LATEST_OUT" | grep -qF -- "$1" || fail "最新快照应含 $1（$LATEST_OUT）"
}

step_then_目标与快照全等() {
  diff -r --exclude=sha256sums.txt --exclude=modes.txt "$BACKUP_SNAP" "$CORE_STATE_DIR/fixtures/target" \
    || fail "恢复后目标与快照不一致"
}

step_then_目标文件权限为() {
  # 目标文件权限为 <mode> 于 <相对路径>
  local m
  m=$(stat -c '%a' "$CORE_STATE_DIR/fixtures/target/$3")
  [ "$m" = "$1" ] || fail "目标文件权限: 期望 $1 实际 $m（$3）"
}
