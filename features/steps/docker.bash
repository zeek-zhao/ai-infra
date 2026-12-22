# features/steps/docker.bash —— docker 原语层步骤（bats 驱动；依赖 steps/core.bash 已加载）
#
# 夹具纪律（清理红线）：全部临时容器/卷带唯一标签 ai-infra.test=$DOCKER_TAG，
# teardown 按该标签过滤清理，严禁无过滤全量删除。
# 被测入口：common/docker/cli.sh（shell 权威单实现，Q10：核心层以外不做 py 镜像）。
# 故障注入（仅测试用，实现同协议）：DOCKER_FAULT_NOBIN=1 → 视 docker 不存在；
# DOCKER_FAULT_DAEMON=1 → 视 daemon 不可达；DOCKER_FAULT_VERSION=<ver> → 以注入
# 版本替代 daemon 实测（daemon 版本无法降级，DK-DMN-002 以此触达；
# 真实路径以宿主 daemon 28.4.0 为对象）。

DOCKER_TAG=""

docker_setup() {
  core_setup
  # 夹具标签唯一化（harness 侧自产随机；core_rand4 属实现文件，harness 不可用）
  DOCKER_TAG="step5-$(date +%s)-$RANDOM-$$"
}

docker_teardown() {
  docker_cleanup
  core_teardown
}

docker_cleanup() {
  command -v docker >/dev/null 2>&1 || return 0
  # 清理红线：只按本场景测试标签过滤，绝不无过滤删除
  local cids vols
  cids=$(docker ps -aq --filter "label=ai-infra.test=$DOCKER_TAG" 2>/dev/null)
  if [ -n "$cids" ]; then docker rm -f $cids >/dev/null 2>&1 || true; fi
  vols=$(docker volume ls -q --filter "label=ai-infra.test=$DOCKER_TAG" 2>/dev/null)
  if [ -n "$vols" ]; then docker volume rm $vols >/dev/null 2>&1 || true; fi
  return 0
}

# ── 被测调用（docker 层入口；记录复用 core_record 供断言取值）──────
docker_call() {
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
    run --separate-stderr "${pre[@]}" $FAULT_ENV /bin/sh "$CORE_ROOT/common/docker/cli.sh" "$f" "$@" < "$redir"
  else
    run --separate-stderr "${pre[@]}" $FAULT_ENV /bin/sh "$CORE_ROOT/common/docker/cli.sh" "$f" "$@"
  fi
  if [ -n "$payload_file" ]; then rm -f "$payload_file"; fi
  core_record "$f"
}

# ── Given：容器 / 卷夹具 ─────────────────────────────────────────
step_given_已有三个带标签的测试容器() {
  local i name
  for i in 1 2 3; do
    name="dk-t-${DOCKER_TAG}-c$i"
    docker create --label "ai-infra.test=$DOCKER_TAG" --name "$name" ubuntu:26.04 true >/dev/null \
      || fail "夹具容器创建失败: $name"
  done
}

step_given_已有十一个带标签的测试容器() {
  local i name
  for i in 1 2 3 4 5 6 7 8 9 10 11; do
    name="dk-t-${DOCKER_TAG}-m$i"
    docker create --label "ai-infra.test=$DOCKER_TAG" --name "$name" ubuntu:26.04 true >/dev/null \
      || fail "夹具容器创建失败: $name"
  done
}

step_given_已有标签齐备的测试卷() {
  docker volume create \
    --label "ai-infra.test=$DOCKER_TAG" \
    --label ai-infra.managed=true \
    --label ai-infra.solution=devbox-ssh \
    "dk-t-$DOCKER_TAG-ok" >/dev/null || fail "夹具卷创建失败: 齐备卷"
}

step_given_已有无标签的测试卷() {
  docker volume create \
    --label "ai-infra.test=$DOCKER_TAG" \
    "dk-t-$DOCKER_TAG-nolabel" >/dev/null || fail "夹具卷创建失败: 无标签卷"
}

step_given_已有方案标签不匹配的测试卷() {
  docker volume create \
    --label "ai-infra.test=$DOCKER_TAG" \
    --label ai-infra.managed=true \
    --label ai-infra.solution=other-solution \
    "dk-t-$DOCKER_TAG-wrong" >/dev/null || fail "夹具卷创建失败: 不匹配卷"
}

# ── When：dk_cli / dk_rm / dk_volume_check ──────────────────────
step_when_包装执行docker命令() {
  docker_call dk_cli "$1"
}

step_when_注入故障后包装执行docker命令() {
  # $1=故障名（无可执行文件 | daemon不可达 | 低版本） $2=docker 子命令
  case $1 in
    无可执行文件) FAULT_ENV=DOCKER_FAULT_NOBIN=1 ;;
    daemon不可达) FAULT_ENV=DOCKER_FAULT_DAEMON=1 ;;
    低版本)       FAULT_ENV="DOCKER_FAULT_VERSION=9.9.9" ;;
    *) fail "未知故障注入: $1"; return ;;
  esac
  docker_call dk_cli "$2"
  FAULT_ENV=""
}

step_when_无过滤清理容器() {
  docker_call dk_rm
}

step_when_按标签清理容器() {
  # 过滤标签 = 本场景夹具标签；可选「已确认」走 --yes
  if [ "${1:-}" = 已确认 ]; then
    docker_call dk_rm --label "ai-infra.test=$DOCKER_TAG" --yes
  else
    docker_call dk_rm --label "ai-infra.test=$DOCKER_TAG"
  fi
}

step_when_校验卷接管资格() {
  # 卷为 <别名> [期望方案为 <ID>] [带接管] [已确认]
  local vol="" sol="" takeover=0 yes=0 mode=""
  while [ $# -gt 0 ]; do
    case $1 in
      卷为)     mode=vol; shift ;;
      期望方案为) sol=$2; shift 2 ;;
      带接管)   takeover=1; shift ;;
      已确认)   yes=1; shift ;;
      *) case $mode in vol) vol=$1 ;; esac; shift ;;
    esac
  done
  case $vol in
    齐备卷)   vol="dk-t-$DOCKER_TAG-ok" ;;
    无标签卷) vol="dk-t-$DOCKER_TAG-nolabel" ;;
    不匹配卷) vol="dk-t-$DOCKER_TAG-wrong" ;;
    不存在的卷) vol="dk-t-$DOCKER_TAG-missing" ;;
  esac
  local -a args=("$vol")
  [ -n "$sol" ] && args+=(--solution "$sol")
  [ "$takeover" = 1 ] && args+=(--take-over)
  [ "$yes" = 1 ] && args+=(--yes)
  docker_call dk_volume_check "${args[@]}"
}

# ── Then：docker 层断言 ──────────────────────────────────────────
step_then_命中清单已打印() {
  printf '%s' "$LAST_STDOUT" | grep -q '^hit=' || fail "stdout 应含命中清单 hit= 行（实际: $LAST_STDOUT）"
}

step_then_归属已报出() {
  printf '%s' "$LAST_STDERR" | grep -q 'owner_solution=' || fail "stderr 应报出卷归属 owner_solution=（stderr: $LAST_STDERR）"
}

step_then_归属已报出为() {
  printf '%s' "$LAST_STDERR" | grep -q "owner_solution=$1" || fail "stderr 应报出 owner_solution=$1（stderr: $LAST_STDERR）"
}

step_then_接管事件已记录() {
  printf '%s' "$LAST_STDERR" | grep -q '接管' || fail "事件流应记录接管（stderr: $LAST_STDERR）"
}

step_then_输出键_exists_值为()     { core_assert_kv exists "$1"; }
step_then_输出键_managed_值为()    { core_assert_kv managed "$1"; }
step_then_输出键_solution_值为()   { core_assert_kv solution "$1"; }
step_then_输出键_taken_over_值为() { core_assert_kv taken_over "$1"; }
