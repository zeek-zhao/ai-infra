#!/bin/bash
# features/run.sh —— BDD 场景运行器（bats 驱动）
#
# 用法:
#   ./features/run.sh all              # 全部场景
#   ./features/run.sh evt|report|fs|util
#
# 环境变量:
#   IMPL=sh|py    被测实现（默认 sh；py 为镜像实现）
#   BATS_BIN      bats 可执行路径（默认从 PATH 查找）
#
# 机制: .feature 是场景唯一源；本脚本用 steps/core.bash 里的 gherkin_scenarios
# 把场景即时编译为 bats 测试（.gen-*.bats，临时文件，跑完即清），再交给 bats 执行。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
IMPL=${IMPL:-sh}
export CORE_ROOT=$ROOT
export CORE_IMPL=$IMPL

# shellcheck source=steps/core.bash
source "$ROOT/features/steps/core.bash"

BATS_BIN=${BATS_BIN:-}
if [ -z "$BATS_BIN" ]; then
  BATS_BIN=$(command -v bats || true)
fi
if [ -z "$BATS_BIN" ]; then
  echo "错误: 未找到 bats。请安装 bats-core（容器内 apt install bats）或用 BATS_BIN 指定路径" >&2
  exit 1
fi

case "${1:-all}" in
  all) targets="evt report fs util auth confirm lock env net" ;;
  evt|report|fs|util|auth|confirm|lock|env|net) targets="$1" ;;
  *)
    echo "用法: $0 [all|evt|report|fs|util|auth|confirm|lock|env|net]" >&2
    exit 1
    ;;
esac

gen_files=""
cleanup() {
  if [ -n "$gen_files" ]; then
    # shellcheck disable=SC2086
    rm -f $gen_files
  fi
}
trap cleanup EXIT

rc=0
for t in $targets; do
  feat="$ROOT/features/core/$t.feature"
  if [ ! -f "$feat" ]; then
    echo "错误: 场景文件不存在: $feat" >&2
    exit 1
  fi
  gen="$ROOT/features/core/.gen-$t.bats"
  gen_files="$gen_files $gen"
  {
    gherkin_scenarios "$t" "$feat" | awk '
      BEGIN {
        print "load \x27../steps/core\x27"
        print "bats_require_minimum_version 1.5.0"
        print ""
        print "setup() { core_setup; }"
        print "teardown() { core_teardown; }"
      }
      /^===/ {
        if (name != "") print "}"
        name = substr($0, 4)
        print ""
        print "@test \"" name "\" {"
        next
      }
      /^TAG / { print "  # " substr($0, 5); next }
      /^(Given|When|Then|And|But) / {
        line = $0
        gsub(/"/, "\\\\\"", line)
        print "  step_dispatch \"" line "\""
        next
      }
      END { if (name != "") print "}" }
    '
  } > "$gen"
  echo "── 运行场景组: $t（IMPL=$CORE_IMPL）──" >&2
  "$BATS_BIN" "$gen" || rc=1
done

exit $rc
