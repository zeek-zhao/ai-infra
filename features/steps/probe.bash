#!/bin/bash
# features/steps/probe.bash —— version-probe 步骤（依赖 steps/core.bash 已加载）
#
# 被测入口：scripts/version-probe（--offline 夹具驱动确定性测试）。
# 夹具目录：scripts/version-probe.d/fixtures/（GitHub API/dist index/imagetools 输出样例）。

PROBE="$CORE_ROOT/scripts/version-probe"
PROBE_FIXTURES="$CORE_ROOT/scripts/version-probe.d/fixtures"

pr_call() { # <args...>
  run --separate-stderr env CORE_STATE_DIR="$CORE_STATE_DIR" LANG=C.UTF-8 $FAULT_ENV "$PROBE" "$@"
  core_record "pr_probe"
}

# ── Given ────────────────────────────────────────────────────────
step_given_登记表副本已就绪() {
  cp "$CORE_ROOT/config/image-registry.yaml" "$CORE_STATE_DIR/image-registry.yaml"
  # 阶段 C 已回填部分版本；为确定性测试在副本上重置 node 为占位（占位→探测值语义）
  python3 - "$CORE_STATE_DIR/image-registry.yaml" <<'PY2'
import re, sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = re.sub(r'(node: ")[^"]*(")', r'\g<1>探测最新(D26)\g<2>', s, count=1)
open(p, "w", encoding="utf-8").write(s)
PY2
}

# ── When ─────────────────────────────────────────────────────────
step_when_探测版本() {
  # 探测版本 [离线] [回写] [缺夹具] [目标为 N]
  [ -f "$CORE_STATE_DIR/image-registry.yaml" ] || \
    cp "$CORE_ROOT/config/image-registry.yaml" "$CORE_STATE_DIR/image-registry.yaml"
  local -a args=(--registry "$CORE_STATE_DIR/image-registry.yaml" --date 2026-12-23)
  local missing=0 target=""
  while [ $# -gt 0 ]; do
    case $1 in
      离线)   args+=(--offline); shift ;;
      回写)   args+=(--write); shift ;;
      缺夹具) missing=1; shift ;;
      目标为) target=$2; shift 2 ;;
      *)      shift ;;
    esac
  done
  if [ "$missing" = 1 ]; then
    mkdir -p "$CORE_STATE_DIR/empty-fixtures"
    args+=(--fixtures "$CORE_STATE_DIR/empty-fixtures")
  else
    args+=(--fixtures "$PROBE_FIXTURES")
  fi
  [ -n "$target" ] && args+=("$target")
  pr_call "${args[@]}"
}

step_when_再次探测版本() {
  # 二跑前快照（供幂等断言：cmp 两次回写产物）
  cp "$CORE_STATE_DIR/image-registry.yaml" "$CORE_STATE_DIR/image-registry.snap"
  step_when_探测版本 "$@"
}

step_when_探测_digest() {
  # 探测 digest 离线 镜像为 <name>（dispatch 剥前缀后 $3=name）
  local name="$3"
  step_when_探测版本 离线 目标为 "$name"
}

# ── Then ─────────────────────────────────────────────────────────
step_then_报告行含组件() {
  # 报告行含组件 <name> 状态 <CHANGED|UNCHANGED>（dispatch 剥关键字后 $1=名 $3=状态）
  local name="$1" state="$3"
  printf '%s' "$LAST_STDOUT" | grep -Eq "^PROBE $name upstream=[^ ]+ registry=[^ ]+ $state$" \
    || fail "报告应含 PROBE $name … $state 行（stdout: $LAST_STDOUT）"
}

step_then_报告行格式合法() {
  printf '%s' "$LAST_STDOUT" | grep -Eq "^PROBE $1 upstream=[^ ]+ registry=[^ ]+ (CHANGED|UNCHANGED)$" \
    || fail "报告行四段结构不合法（stdout: $LAST_STDOUT）"
}

step_then_报告行含() {
  # 报告行含 <name> 状态 <state>（registry 登记值可含空格 → .* 宽松匹配）
  local name="$1" state="$3"
  printf '%s' "$LAST_STDOUT" | grep -Eq "^PROBE $name upstream=.* registry=.* $state$" \
    || fail "报告应含 PROBE $name … $state 行（stdout: $LAST_STDOUT）"
}

step_then_输出_digest_为_sha256_前缀() {
  printf '%s' "$LAST_STDOUT" | grep -Eq "^DIGEST [a-z0-9.-]+ .*sha256:[0-9a-f]{64}" \
    || fail "DIGEST 行应含 sha256 摘要（stdout: $LAST_STDOUT）"
}

step_then_登记表已回写() {
  # 该目标的具体键值应已替换（不再以「探测最新」占位开头）
  local line val
  line=$(grep -m1 "name: $1," "$CORE_STATE_DIR/image-registry.yaml" || true)
  [ -n "$line" ] || fail "登记表缺 $1 条目"
  val=$(printf '%s' "$line" | grep -oE "$1: \"[^\"]*\"" | head -1)
  [ -n "$val" ] || fail "登记表 $1 未找到键值（行: $line）"
  if printf '%s' "$val" | grep -q '探测最新'; then
    fail "登记表 $1 仍留探测最新占位（$val）"
  fi
}

step_then_两次回写零_diff() {
  # 二跑 --write 后与一跑产物逐字节一致（幂等）
  cmp -s "$CORE_STATE_DIR/image-registry.yaml" "$CORE_STATE_DIR/image-registry.snap" \
    || fail "回写不幂等（二跑产生 diff）"
}
