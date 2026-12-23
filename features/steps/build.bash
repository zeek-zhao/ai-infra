# features/steps/build.bash —— 分层构建引擎步骤（依赖 steps/core.bash 已加载）
#
# 被测入口：common/layered-build/cli.sh（消费 common/docker 的 dk_cli）。
# 场景要求：基底容器挂载 docker.sock（真实构建于宿主 buildkit）、
# /secrets 只读挂载凭据文件（ghcr 登录，零回显）。
# 缓存：场景用 type=local（CORE_STATE_DIR/buildcache，离线可复现）；
# ghcr registry 缓存（<artifact>-cache:buildkit）在真实推送场景验证。

step_then_输出键_hit_值为正整数() {
  local v
  v=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^hit=//p' | head -n 1)
  case $v in
    ''|*[!0-9]*) fail "hit 应为正整数，实际 ${v:-<空>}" ;;
    *) [ "$v" -gt 0 ] || fail "hit 应大于 0，实际 $v" ;;
  esac
}

step_then_输出键_miss_值为正整数() {
  local v
  v=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^miss=//p' | head -n 1)
  case $v in
    ''|*[!0-9]*) fail "miss 应为正整数，实际 ${v:-<空>}" ;;
    *) [ "$v" -gt 0 ] || fail "miss 应大于 0，实际 $v" ;;
  esac
}

step_then_缓存事件已记录() {
  printf '%s' "$LAST_STDERR" | grep -q 'HIT=' || fail "事件流应含缓存 HIT 汇总行（stderr: $LAST_STDERR）"
}

step_then_输出键_digest_值以_sha256_开头() {
  local v
  v=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^digest=//p' | head -n 1)
  case $v in
    sha256:*) : ;;
    *) fail "digest 应以 sha256: 开头，实际 ${v:-<空>}" ;;
  esac
}

step_then_输出键_smoke_cred_值非空() {
  local v
  v=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^smoke_cred=//p' | head -n 1)
  [ -n "$v" ] || fail "smoke_cred 应非空"
}

step_then_冒烟凭证文件存在() {
  local v
  v=$(printf '%s\n' "$LAST_STDOUT" | sed -n 's/^smoke_cred=//p' | head -n 1)
  [ -f "$v" ] || fail "冒烟凭证文件应存在: $v"
}

step_then_输出键_pushed_值为() { core_assert_kv pushed "$1"; }

# ── Given / When ─────────────────────────────────────────────────
step_given_已登录_ghcr() {
  # 凭据文件只读挂载于 /secrets/token（零回显：token 只经 stdin 进 docker login）
  if [ ! -r /secrets/token ]; then
    fail "凭据文件不可读（需挂载 /home/jenkins/.zeek/.secrets:/secrets:ro）"
  fi
  local tok
  tok=$(grep '^GH_TOKEN:' /secrets/token | awk '{print $2}' | tr -d '"')
  [ -n "$tok" ] || fail "凭据文件缺 GH_TOKEN"
  printf '%s' "$tok" | docker login ghcr.io -u zeek-zhao --password-stdin >/dev/null 2>&1 \
    || fail "ghcr 登录失败"
}

bld_setup() {
  core_setup
  local fx="$CORE_STATE_DIR/fixtures"
  mkdir -p "$fx" "$CORE_STATE_DIR/buildcache"
  cat > "$fx/Dockerfile.unpinned" <<'EOF'
FROM ubuntu:26.04
RUN true
EOF
  cat > "$fx/Dockerfile.badcmd" <<'EOF'
FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd
RUN exit 1
EOF
}

bld_teardown() {
  core_teardown
}

bld_call() { # <fn> [args...]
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
    run --separate-stderr "${pre[@]}" $FAULT_ENV /bin/sh "$CORE_ROOT/common/layered-build/cli.sh" "$f" "$@" < "$redir"
  else
    run --separate-stderr "${pre[@]}" $FAULT_ENV /bin/sh "$CORE_ROOT/common/layered-build/cli.sh" "$f" "$@"
  fi
  if [ -n "$payload_file" ]; then rm -f "$payload_file"; fi
  core_record "$f"
}

step_when_构建制品() {
  # 制品为 X [上下文为 仓库根] Dockerfile 为 F [缓存类型为 local|registry]
  # [缓存目录为 D] [缓存引用为 R] [标签为 IMAGE]
  local artifact="" dockerfile="" ctype="" cdir="" cref="" image=""
  while [ $# -gt 0 ]; do
    case $1 in
      制品为)     artifact=$2; shift 2 ;;
      上下文为)   shift 2 ;;
      Dockerfile) shift 2; dockerfile=$1; shift ;;
      缓存类型为) ctype=$2; shift 2 ;;
      缓存目录为) cdir=$2; shift 2 ;;
      缓存引用为) cref=$2; shift 2 ;;
      标签为)     image=$2; shift 2 ;;
      *)          shift ;;
    esac
  done
  local -a args=("$artifact" "$CORE_ROOT")
  case $dockerfile in
    common/*|docker/*) args+=("$CORE_ROOT/$dockerfile") ;;
    *)                 args+=("$CORE_STATE_DIR/fixtures/$dockerfile") ;;
  esac
  if [ -n "$image" ]; then args+=(--image "$image"); fi
  if [ -n "$ctype" ]; then args+=(--cache-type "$ctype"); fi
  if [ -n "$cdir" ]; then args+=(--cache-dir "$CORE_STATE_DIR/$cdir"); fi
  if [ -n "$cref" ]; then args+=(--cache-ref "$cref"); fi
  bld_call bld_build "${args[@]}"
}

step_when_冒烟制品() {
  # 制品为 X 镜像为 Y
  local artifact="$2" image="$4"
  bld_call bld_smoke "$artifact" "$image"
}

step_when_推送制品() {
  # 制品为 X 镜像为 Y 标签为 T
  local artifact="$2" image="$4" tag="$6"
  bld_call bld_push "$artifact" "$image" "$tag"
}

step_when_拉取验证() {
  # 拉取验证 镜像为 <ref>（registry 拉取——下游验证一律 registry 拉取（红线改向））
  local image="$2"
  PULL_IMAGE="$image"
  export PULL_IMAGE
  run --separate-stderr env CORE_STATE_DIR="$CORE_STATE_DIR" LANG=C.UTF-8 $FAULT_ENV docker pull "$image"
  core_record "bld_pull"
}

step_then_拉取成功() {
  # registry 拉取验证（红线改向：下游验证一律 registry 拉取）
  docker image inspect "${PULL_IMAGE:-}" >/dev/null 2>&1 \
    || fail "拉取验证失败：镜像不在本地（$PULL_IMAGE）"
}
