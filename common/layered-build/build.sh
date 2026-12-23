# common/layered-build/build.sh —— 分层构建引擎（功能层，shell 权威单实现）
#
# 契约：contracts/build.yaml（build@1.0.0，待需求方确认）；错误码 ⊆ errors.yaml
# （DK-BLD-001 上下文/Dockerfile 缺失、DK-BLD-002 缓存引用命中业务 tag、
#   DK-BLD-003 推送缺少校验凭证、DK-CLI-002 经 dk_cli 透传）。
# 消费原语层 common/docker 的 dk_cli（统一包装：二进制/daemon/版本前置检查），
# 不重复实现（03 §4.1 分层判据）。dash 兼容；stdout 只出数据；日志与事件走 stderr。
#
# 缓存可观测：buildx --progress=plain 输出逐层解析——每个 CACHED 层记 HIT 事件，
# 结束记「构建缓存: HIT=<n> MISS=<m>」汇总（03 §4.1 验收：缓存命中可观测）。
# FROM 未锁 digest / tag 纪律违规为参数级策略闸门：裸退 1 无语义码（契约注明，
# 是否专码留需求方）。先测后推：bld_smoke 写校验凭证，bld_push 无凭证 DK-BLD-003。

_here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=../docker/docker.sh
. "$_here/../docker/docker.sh"

# ── bld_build ────────────────────────────────────────────────────
bld_build() { # <artifact> <context> <dockerfile> [--image I] [--cache-type local|registry] [--cache-dir D] [--cache-ref R]
  local artifact="${1:-}" ctx="${2:-}" df="${3:-}"
  if [ $# -ge 3 ]; then shift 3; fi
  local image="" ctype="registry" cdir="" cref=""
  while [ $# -gt 0 ]; do
    case $1 in
      --image)      image=$2; shift 2 ;;
      --cache-type) ctype=$2; shift 2 ;;
      --cache-dir)  cdir=$2; shift 2 ;;
      --cache-ref)  cref=$2; shift 2 ;;
      *)            shift ;;
    esac
  done
  if [ -z "$artifact" ] || [ -z "$ctx" ] || [ -z "$df" ] || [ ! -d "$ctx" ] || [ ! -f "$df" ]; then
    core_fail DK-BLD-001 "构建上下文或 Dockerfile 缺失: ctx=$ctx dockerfile=$df"
    return $?
  fi
  # 缓存引用：显式覆盖 → 闸门校验（-cache:buildkit 结尾）；缺省派生
  local cache_ref reg=""
  if [ -n "$cref" ]; then
    cache_ref=$cref
    case $cache_ref in
      *-cache:buildkit) ;;
      *)
        core_fail DK-BLD-002 "缓存引用命中业务 tag: $cache_ref（须以 -cache:buildkit 结尾）"
        return $?
        ;;
    esac
  else
    if [ -n "$image" ]; then
      case $image in
        */*) reg=${image%/*} ;;
        *)   reg="" ;;
      esac
      cache_ref="${reg:+$reg/}$artifact-cache:buildkit"
    else
      cache_ref="$artifact-cache:buildkit"
    fi
  fi
  # FROM digest 闸门（参数级策略闸门，无语义码；多阶段全查）
  while IFS= read -r line; do
    t=$(printf '%s' "$line" | sed 's/^[[:space:]]*//')
    case $t in
      FROM\ *)
        rest=${t#FROM }
        case $rest in
          *@sha256:[0-9a-f]*) ;;
          *)
            core_fail DK-BLD-004 "FROM 行未锁定 digest: $t（须带 @sha256，AGENTS.md 硬约束 5 闸门）"
            return $?
            ;;
        esac
        ;;
    esac
  done < "$df"
  # 组装 buildx（缓存引用按类型）；docker driver 不支持 cache export，
  # 统一用 docker-container builder（幂等引导，名字过滤创建——清理红线风格）
  local builder="ai-infra-builder"
  docker buildx inspect "$builder" >/dev/null 2>&1 \
    || docker buildx create --driver docker-container --name "$builder" >/dev/null 2>&1
  local bx="buildx --builder $builder build --progress=plain"
  if [ -n "$image" ]; then
    bx="$bx -t $image --load"   # docker-container driver：--load 才导入 daemon 供冒烟
  fi
  case $ctype in
    local)
      if [ -z "$cdir" ]; then
        printf 'bld_build: local 缓存需要 --cache-dir <目录>\n' >&2
        return 1
      fi
      bx="$bx --cache-from type=local,src=$cdir --cache-to type=local,dest=$cdir,mode=max"
      ;;
    *)
      bx="$bx --cache-from type=registry,ref=$cache_ref --cache-to type=registry,ref=$cache_ref,mode=max"
      ;;
  esac
  bx="$bx -f $df $ctx"
  local outfile="$CORE_STATE_DIR/bld-build.$$.log" rc cached total miss
  dk_cli $bx > "$outfile" 2>&1
  rc=$?
  if [ "$rc" -ne 0 ]; then
    tail -n 5 "$outfile" >&2
    core_fail DK-CLI-002 "buildx 构建失败: $df"
    rm -f "$outfile"
    return 1
  fi
  # 缓存可观测：逐层 HIT 事件 + HIT/MISS 汇总
  cached=$(grep -cE '^#[0-9]+ CACHED' "$outfile" || true)
  total=$(grep -cE '^#[0-9]+ \[' "$outfile" || true)
  miss=$(( total - cached ))
  [ "$miss" -ge 0 ] || miss=0
  grep -E '^#[0-9]+ CACHED' "$outfile" | while IFS= read -r l; do
    core_emit_event INFO core.build - "缓存 HIT: ${l#* }"
  done
  core_emit_event INFO core.build - "构建缓存: HIT=$cached MISS=$miss"
  printf 'hit=%s\nmiss=%s\n' "$cached" "$miss"
  rm -f "$outfile"
  return 0
}

# ── bld_smoke ────────────────────────────────────────────────────
bld_smoke() { # <artifact> <image_ref>
  local artifact="${1:-}" image="${2:-}"
  if [ -z "$artifact" ] || [ -z "$image" ]; then
    printf 'bld_smoke: 用法 bld_smoke <artifact> <image_ref>\n' >&2
    return 1
  fi
  local rc
  # 冒烟检查项：/bin/sh 为 dash、common/core 在位、PUID/PGID 默认在位
  dk_cli run --rm "$image" /bin/sh -c 'test "$(readlink -f /bin/sh)" = /usr/bin/dash && test -f /usr/lib/ai-infra/core/core.sh && test -n "$PUID" && test -n "$PGID"'
  rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"   # DK-CLI-002 透传（冒烟不过）
  fi
  mkdir -p "$CORE_STATE_DIR/smoke"
  printf '%s %s\n' "$(date -u +%Y%m%dT%H%M%SZ)" "$image" > "$CORE_STATE_DIR/smoke/$artifact.pass"
  core_emit_event INFO core.build - "冒烟通过: $image（凭证已写）"
  printf 'smoke_cred=%s\n' "$CORE_STATE_DIR/smoke/$artifact.pass"
  return 0
}

# ── bld_push ─────────────────────────────────────────────────────
bld_push() { # <artifact> <image_ref> <tag>
  local artifact="${1:-}" image="${2:-}" tag="${3:-}"
  if [ -z "$artifact" ] || [ -z "$image" ] || [ -z "$tag" ]; then
    printf 'bld_push: 用法 bld_push <artifact> <image_ref> <tag>\n' >&2
    return 1
  fi
  case $tag in
    stable|stable-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;;
    *)
      printf 'bld_push: tag 纪律违规: %s（仅 stable / stable-<yyyymmdd>）\n' "$tag" >&2
      return 1
      ;;
  esac
  # D23 硬闸：镜像推送只经 GitHub Actions 流水线——本地/手动推送一律拒绝
  # （环境标识：GITHUB_ACTIONS/GITHUB_TOKEN/GHCR_PUSH_TOKEN 任一在位方视为 CI 语境）
  if [ -z "${GITHUB_ACTIONS:-}" ] && [ -z "${GITHUB_TOKEN:-}" ] && [ -z "${GHCR_PUSH_TOKEN:-}" ]; then
    core_fail DK-BLD-003 "镜像推送只经 GitHub Actions 流水线（本地/手动推送禁用，D23；artifact=$artifact）"
    return $?
  fi
  local cred="$CORE_STATE_DIR/smoke/$artifact.pass"
  if [ ! -f "$cred" ] || ! grep -qF -- "$image" "$cred"; then
    core_fail DK-BLD-003 "推送缺少校验凭证或凭证与镜像不匹配: $artifact（红不入库）"
    return $?
  fi
  local outfile="$CORE_STATE_DIR/bld-push.$$.log" rc digest
  dk_cli push "$image" > "$outfile" 2>&1
  rc=$?
  if [ "$rc" -ne 0 ]; then
    tail -n 5 "$outfile" >&2
    core_fail DK-CLI-002 "docker push 失败: $image"
    rm -f "$outfile"
    return 1
  fi
  digest=$(grep -oE 'digest: sha256:[0-9a-f]{64}' "$outfile" | head -n 1 | sed 's/^digest: //')
  core_emit_event INFO core.build - "已推送: $image digest=$digest"
  printf 'pushed=%s\ndigest=%s\n' "$image" "$digest"
  rm -f "$outfile"
  return 0
}
