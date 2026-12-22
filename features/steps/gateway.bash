# features/steps/gateway.bash —— gateway 步骤（依赖 steps/core.bash 已加载）
#
# 被测入口：common/gateway/cli.sh。渲染产物 caddy validate 需 caddy 二进制
# （Given 已就绪 caddy：GitHub release 固定版本官方上游直连）。
# 场景零明文红线：凭据仅以 token_get:<名> 引用形式断言，不出现真实/authkey 明文。

GW_OUT=""

gw_call() { # <fn> [args...]
  local f=$1; shift
  run --separate-stderr env CORE_STATE_DIR="$CORE_STATE_DIR" LANG=C.UTF-8 $FAULT_ENV /bin/sh "$CORE_ROOT/common/gateway/cli.sh" "$f" "$@"
  core_record "$f"
}

step_given_网关启用集已就绪() {
  # 网关启用集已就绪 全关 | homepage | tailscale [easytier] | cloudflared | vpn exit-node | vpn upstream | vpn 非法
  local f="$CORE_STATE_DIR/fixtures/gateway-flags.env"
  : > "$f"
  printf 'SITE_DOMAIN=gw.example.test\n' >> "$f"
  printf 'VPN_UPSTREAM=198.18.0.99:9000\n' >> "$f"
  local mode=""
  while [ $# -gt 0 ]; do
    case $1 in
      全关)        : ;;
      homepage)    printf 'GATEWAY_HOMEPAGE=true\n' >> "$f" ;;
      tailscale)   printf 'GATEWAY_TAILSCALE=true\n' >> "$f" ;;
      easytier)    printf 'GATEWAY_EASYTIER=true\n' >> "$f" ;;
      cloudflared) printf 'GATEWAY_CLOUDFLARED=true\n' >> "$f" ;;
      vpn)         mode="$2"; shift; printf 'GATEWAY_VPN=%s\n' "$mode" >> "$f" ;;
    esac
    shift
  done
  cp "$f" "$CORE_STATE_DIR/fixtures/gateway-flags.active"
}

step_given_已就绪_caddy() {
  if ! command -v caddy >/dev/null 2>&1; then
    curl -fsSL "https://github.com/caddyserver/caddy/releases/download/v2.10.0/caddy_2.10.0_linux_amd64.tar.gz" \
      | tar -xz -C /usr/local/bin caddy || fail "caddy 下载失败（官方 GitHub release 上游）"
  fi
  command -v caddy >/dev/null 2>&1 || fail "caddy 二进制不可得"
}

# ── When ─────────────────────────────────────────────────────────
step_when_渲染入口() {
  local out="caddy.out" sout="" comps=""
  local pending=""
  while [ $# -gt 0 ]; do
    case $1 in
      输出为)
        shift
        if [ "$pending" = services ]; then sout=$1
        elif [ "$pending" = comps ]; then comps=$1
        else out=$1
        fi
        pending=""
        shift ;;
      services) pending=services; shift ;;
      清单输出为) comps=$2; shift 2 ;;
      *)        shift ;;
    esac
  done
  local -a args=(gw_render_entries --config "$CORE_STATE_DIR/fixtures/gateway-flags.active" --out "$CORE_STATE_DIR/$out")
  if [ -n "$sout" ]; then args+=(--services-out "$CORE_STATE_DIR/$sout"); fi
  if [ -n "$comps" ]; then args+=(--components-out "$CORE_STATE_DIR/$comps"); fi
  GW_OUT="$CORE_STATE_DIR/$out"
  gw_call "${args[@]}"
}

step_when_再次渲染入口() {
  step_when_渲染入口 "$@"
}

step_when_校验渲染产物() {
  gw_call gw_validate "$GW_OUT"
}

step_when_启动组件() {
  gw_call gw_component_start "$1" "$GW_OUT"
}

step_when_停止组件() {
  gw_call gw_component_stop "$1"
}

# ── Then ─────────────────────────────────────────────────────────
step_then_两次渲染_byte_一致() {
  cmp -s "$CORE_STATE_DIR/idem1.out" "$CORE_STATE_DIR/idem2.out" \
    || fail "渲染不幂等（idem1 vs idem2 不一致）"
}

step_then_渲染输出不含组件片段标记() {
  if grep -q '# BEGIN' "$GW_OUT"; then
    fail "全关默认不应含组件片段（$GW_OUT）"
  fi
}

step_then_渲染输出含片段标记() {
  grep -qF -- "# BEGIN $*" "$GW_OUT" || fail "渲染输出应含片段标记: # BEGIN $*（$GW_OUT）"
}

step_then_渲染输出含() {
  grep -qF -- "$*" "$GW_OUT" || fail "渲染输出应含: $*（$GW_OUT）"
}

step_then_清单含凭据引用() {
  # 清单含凭据引用 <KEY> 值为 token_get:<名>
  local key="$1" val="$3"
  echo "[dbg] key=$key val=$val LAST_STDOUT=$LAST_STDOUT" >> /work/dp-debug.log
  if [ ! -f "$CORE_STATE_DIR/components.env" ]; then
    fail "组件清单不存在（components-out 未生效？）"
  fi
  grep -qF -- "$key=$val" "$CORE_STATE_DIR/components.env" \
    || fail "组件清单应含 $key=$val（零明文红线）；实际内容：$(cat "$CORE_STATE_DIR/components.env")"
}

step_then_清单含() {
  # 清单含 VPN_MODE 值为 <模式>（KEY=VALUE 断言）
  grep -qF -- "VPN_MODE=$3" "$CORE_STATE_DIR/components.env" \
    || fail "组件清单应含 VPN_MODE=$3（实际：$(cat "$CORE_STATE_DIR/components.env" 2>/dev/null)）"
}

step_then_services_同源生成含() {
  grep -qF -- "$*" "$CORE_STATE_DIR/services.yaml" || fail "services.yaml 应含: $*"
}

step_then_组件进程在跑() {
  pgrep -f "caddy run" >/dev/null 2>&1 || fail "caddy 组件进程未在运行"
}

step_then_组件进程已停() {
  pgrep -f "caddy run" >/dev/null 2>&1 && fail "caddy 组件进程应已停止" || true
}
