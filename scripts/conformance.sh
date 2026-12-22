#!/bin/bash
# scripts/conformance.sh —— sh/py 双实现一致性运行器
#
# 机制（contracts/core.yaml conformance 节）：
#   - 覆盖唯一真源 = features/ 的 @contract 场景；本脚本不做独立用例。
#   - 同一场景分别以 IMPL=sh / IMPL=py 经 features/steps/core.bash 同一派发执行；
#     每条被测调用的四元组（exit / code / stdout_keys / stderr_nonempty）由步骤层
#     记录进 calls.log，两份序列必须逐行一致（REQ-CORE-014：任意一方不同即失败）。
#   - 不一致时打印：哪条场景、哪条元组不一致（diff 视图）。
#
# 用法：scripts/conformance.sh [evt|report|fs|util|auth|confirm|lock|env|net|all]（默认 all）
# 运行环境：基底 ubuntu:26.04 容器（dash / python3 / setpriv 可用）
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
export CORE_ROOT=$ROOT

# shellcheck source=../features/steps/core.bash
source "$ROOT/features/steps/core.bash"

case "${1:-all}" in
  all) targets="evt report fs util auth confirm lock env net" ;;
  evt|report|fs|util|auth|confirm|lock|env|net) targets="$1" ;;
  *)
    echo "用法: $0 [evt|report|fs|util|auth|confirm|lock|env|net|all]" >&2
    exit 1
    ;;
esac

echo "python3: $(python3 --version 2>&1)"
echo "sh: $(readlink -f /bin/sh 2>/dev/null || printf 'unknown')"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/conformance.XXXXXX")
cleanup() { rm -rf "$tmp"; }
trap cleanup EXIT

total=0
same=0
diffs=""

# 拆场景：每场景一个 .steps 文件，首行为 "# name: <场景名>"
split_feature() {
  local feature=$1
  local dir="$tmp/$feature"
  mkdir -p "$dir"
  gherkin_scenarios "$feature" "$ROOT/features/core/$feature.feature" \
    | awk -v dir="$dir" '
      BEGIN { n = 0 }
      /^===/ {
        n++
        file = sprintf("%s/%04d.steps", dir, n)
        name = substr($0, 4)
        printf "# name: %s\n", name > file
        printf "%04d\t%s\n", n, name > (dir "/index.txt")
        next
      }
      /^TAG / { print "  " $0 >> file; next }
      { print >> file }
    '
}

# 单实现跑一个场景：stdout = 调用序列（calls.log 逐行）；步骤失败时输出含 STEP-FAILED 行
run_scenario_impl() {
  local impl=$1 steps=$2
  export CORE_IMPL=$impl
  (
    run() {
      if [ "${1:-}" = "--separate-stderr" ]; then shift; fi
      local outf errf
      outf=$(mktemp)
      errf=$(mktemp)
      # if 上下文隔离 set -e：被测命令的非零退出是数据不是致命错误（同 bats 语义）
      status=0
      if "$@" >"$outf" 2>"$errf"; then
        status=0
      else
        status=$?
      fi
      output=$(cat "$outf")
      stderr=$(cat "$errf")
      rm -f "$outf" "$errf"
      return 0
    }
    fail() {
      printf 'STEP-FAILED %s\n' "$*" >&2
      exit 65
    }
    core_setup
    skipped_first=0
    while IFS= read -r line; do
      if [ "$skipped_first" = 0 ]; then skipped_first=1; continue; fi
      step_dispatch "$line" || {
        printf 'STEP-FAILED %s\n' "$line"
        break
      }
    done < "$steps"
    cat "$CORE_STATE_DIR/calls.log"
    core_teardown
  ) 2>&1
}

for feature in $targets; do
  split_feature "$feature"
  if [ ! -f "$tmp/$feature/index.txt" ]; then
    echo "错误: $feature 无场景" >&2
    exit 1
  fi
  while IFS=$'\t' read -r num name; do
    steps=$(printf '%s/%s.steps' "$tmp/$feature" "$num")
    sh_out=$(run_scenario_impl sh "$steps") || true
    py_out=$(run_scenario_impl py "$steps") || true
    total=$(( total + 1 ))
    if [ -n "$sh_out" ] && [ "$sh_out" = "$py_out" ]; then
      same=$(( same + 1 ))
      printf 'ok   %s :: %s（%s 条调用一致）\n' "$feature" "$name" "$(printf '%s\n' "$sh_out" | wc -l)"
    else
      diffs="$diffs $feature/$num"
      printf 'DIFF %s :: %s\n' "$feature" "$name"
      diff <(printf '%s\n' "$sh_out") <(printf '%s\n' "$py_out") \
        | sed 's/^/     /' | head -n 12
    fi
  done < "$tmp/$feature/index.txt"
done

echo "────────────────────────────────────"
echo "场景总数: $total  一致: $same  不一致: $(( total - same ))"

if [ "$total" -eq 0 ]; then
  echo "错误: 未比对任何场景" >&2
  exit 1
fi
if [ "$same" -ne "$total" ]; then
  echo "不一致场景:$diffs" >&2
  exit 1
fi
exit 0
