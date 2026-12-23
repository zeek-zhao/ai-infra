#!/bin/bash
# features/run.sh —— BDD 场景运行器（bats 驱动）
#
# 用法:
#   ./features/run.sh all              # 全部场景（core + docker）
#   ./features/run.sh evt|report|fs|util|auth|confirm|lock|env|net|cli|volume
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
  all) targets="evt report fs util auth confirm lock env net cli volume init config render backup build deploy gateway probe nodes delivery mirror ci" ;;
  evt|report|fs|util|auth|confirm|lock|env|net|cli|volume|init|config|render|backup|build|deploy|gateway|probe|nodes|delivery|mirror|ci) targets="$1" ;;
  *)
    echo "用法: $0 [all|evt|report|fs|util|auth|confirm|lock|env|net|cli|volume|init|config|render|backup|build|deploy|gateway|probe|nodes|delivery|mirror|ci]" >&2
    exit 1
    ;;
esac

# docker / volume / config / render-backup 组步骤按需加载（含 all）
case " $targets " in
  *" cli "*|*" volume "*|*" init "*)
    if [ ! -r "$ROOT/features/steps/docker.bash" ]; then
      echo "错误: 缺少 features/steps/docker.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/docker.bash
    . "$ROOT/features/steps/docker.bash"
    ;;
esac
case " $targets " in
  *" init "*)
    if [ ! -r "$ROOT/features/steps/volume.bash" ]; then
      echo "错误: 缺少 features/steps/volume.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/volume.bash
    . "$ROOT/features/steps/volume.bash"
    ;;
esac
case " $targets " in
  *" config "*)
    if [ ! -r "$ROOT/features/steps/config.bash" ]; then
      echo "错误: 缺少 features/steps/config.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/config.bash
    . "$ROOT/features/steps/config.bash"
    ;;
esac
case " $targets " in
  *" gateway "*)
    if [ ! -r "$ROOT/features/steps/gateway.bash" ]; then
      echo "错误: 缺少 features/steps/gateway.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/gateway.bash
    . "$ROOT/features/steps/gateway.bash"
    ;;
esac
case " $targets " in
  *" probe "*)
    if [ ! -r "$ROOT/features/steps/probe.bash" ]; then
      echo "错误: 缺少 features/steps/probe.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/probe.bash
    . "$ROOT/features/steps/probe.bash"
    ;;
esac
case " $targets " in
  *" nodes "*)
    if [ ! -r "$ROOT/features/steps/layers.bash" ]; then
      echo "错误: 缺少 features/steps/layers.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/layers.bash
    . "$ROOT/features/steps/layers.bash"
    ;;
esac
case " $targets " in
  *" delivery "*)
    if [ ! -r "$ROOT/features/steps/delivery.bash" ]; then
      echo "错误: 缺少 features/steps/delivery.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/delivery.bash
    . "$ROOT/features/steps/delivery.bash"
    ;;
esac
case " $targets " in
  *" mirror "*)
    if [ ! -r "$ROOT/features/steps/mirror.bash" ]; then
      echo "错误: 缺少 features/steps/mirror.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/mirror.bash
    . "$ROOT/features/steps/mirror.bash"
    ;;
esac
case " $targets " in
  *" ci "*)
    if [ ! -r "$ROOT/features/steps/ci.bash" ]; then
      echo "错误: 缺少 features/steps/ci.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/ci.bash
    . "$ROOT/features/steps/ci.bash"
    ;;
esac
case " $targets " in
  *" render "*|*" backup "*)
    if [ ! -r "$ROOT/features/steps/render-backup.bash" ]; then
      echo "错误: 缺少 features/steps/render-backup.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/render-backup.bash
    . "$ROOT/features/steps/render-backup.bash"
    ;;
esac
case " $targets " in
  *" build "*)
    if [ ! -r "$ROOT/features/steps/build.bash" ]; then
      echo "错误: 缺少 features/steps/build.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/build.bash
    . "$ROOT/features/steps/build.bash"
    ;;
esac
case " $targets " in
  *" deploy "*)
    if [ ! -r "$ROOT/features/steps/deploy.bash" ]; then
      echo "错误: 缺少 features/steps/deploy.bash" >&2
      exit 1
    fi
    # shellcheck source=steps/deploy.bash
    . "$ROOT/features/steps/deploy.bash"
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
  case $t in
    cli|volume)
      feat="$ROOT/features/docker/$t.feature"
      gen="$ROOT/features/docker/.gen-$t.bats"
      extra_load="load '../steps/docker'"
      setup_line='setup() { docker_setup; }'
      teardown_line='teardown() { docker_teardown; }'
      ;;
    init)
      feat="$ROOT/features/volume/$t.feature"
      gen="$ROOT/features/volume/.gen-$t.bats"
      extra_load="load '../steps/docker'
load '../steps/volume'"
      setup_line='setup() { volume_setup; }'
      teardown_line='teardown() { volume_teardown; }'
      ;;
    config)
      feat="$ROOT/features/config/$t.feature"
      gen="$ROOT/features/config/.gen-$t.bats"
      extra_load="load '../steps/config'"
      setup_line='setup() { config_setup; }'
      teardown_line='teardown() { config_teardown; }'
      ;;
    gateway)
      feat="$ROOT/features/gateway/$t.feature"
      gen="$ROOT/features/gateway/.gen-$t.bats"
      extra_load="load '../steps/gateway'"
      setup_line='setup() { core_setup; }'
      teardown_line='teardown() { core_teardown; }'
      ;;
    probe)
      feat="$ROOT/features/probe/$t.feature"
      gen="$ROOT/features/probe/.gen-$t.bats"
      extra_load="load '../steps/probe'"
      setup_line='setup() { core_setup; }'
      teardown_line='teardown() { core_teardown; }'
      ;;
    nodes)
      feat="$ROOT/features/nodes/$t.feature"
      gen="$ROOT/features/nodes/.gen-$t.bats"
      extra_load="load '../steps/layers'"
      setup_line='setup() { core_setup; }'
      teardown_line='teardown() { core_teardown; }'
      ;;
    delivery)
      feat="$ROOT/features/delivery/$t.feature"
      gen="$ROOT/features/delivery/.gen-$t.bats"
      extra_load="load '../steps/delivery'"
      setup_line='setup() { core_setup; }'
      teardown_line='teardown() { core_teardown; }'
      ;;
    mirror)
      feat="$ROOT/features/mirror/$t.feature"
      gen="$ROOT/features/mirror/.gen-$t.bats"
      extra_load="load '../steps/mirror'"
      setup_line='setup() { core_setup; }'
      teardown_line='teardown() { core_teardown; }'
      ;;
    ci)
      feat="$ROOT/features/ci/$t.feature"
      gen="$ROOT/features/ci/.gen-$t.bats"
      extra_load="load '../steps/ci'"
      setup_line='setup() { core_setup; }'
      teardown_line='teardown() { core_teardown; }'
      ;;
    render)
      feat="$ROOT/features/render/$t.feature"
      gen="$ROOT/features/render/.gen-$t.bats"
      extra_load="load '../steps/render-backup'"
      setup_line='setup() { rb_setup; }'
      teardown_line='teardown() { rb_teardown; }'
      ;;
    backup)
      feat="$ROOT/features/backup/$t.feature"
      gen="$ROOT/features/backup/.gen-$t.bats"
      extra_load="load '../steps/render-backup'"
      setup_line='setup() { rb_setup; }'
      teardown_line='teardown() { rb_teardown; }'
      ;;
    build)
      feat="$ROOT/features/build/$t.feature"
      gen="$ROOT/features/build/.gen-$t.bats"
      extra_load="load '../steps/build'"
      setup_line='setup() { bld_setup; }'
      teardown_line='teardown() { bld_teardown; }'
      ;;
    deploy)
      feat="$ROOT/features/deploy/$t.feature"
      gen="$ROOT/features/deploy/.gen-$t.bats"
      extra_load="load '../steps/deploy'"
      setup_line='setup() { dp_setup; }'
      teardown_line='teardown() { dp_teardown; }'
      ;;
    *)
      feat="$ROOT/features/core/$t.feature"
      gen="$ROOT/features/core/.gen-$t.bats"
      extra_load=""
      setup_line='setup() { core_setup; }'
      teardown_line='teardown() { core_teardown; }'
      ;;
  esac
  if [ ! -f "$feat" ]; then
    echo "错误: 场景文件不存在: $feat" >&2
    exit 1
  fi
  gen_files="$gen_files $gen"
  {
    gherkin_scenarios "$t" "$feat" | awk -v setup_line="$setup_line" -v teardown_line="$teardown_line" -v extra_load="$extra_load" '
      BEGIN {
        print "load \x27../steps/core\x27"
        if (extra_load != "") print extra_load
        print "bats_require_minimum_version 1.5.0"
        print ""
        print setup_line
        print teardown_line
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
