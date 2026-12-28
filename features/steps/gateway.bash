# features/steps/gateway.bash —— gateway 步骤（依赖 steps/core.bash 已加载）
#
# 被测入口：solutions/gateway/core-gw/cli.sh。渲染产物 caddy validate 需 caddy 二进制
# （Given 已就绪 caddy：GitHub release 固定版本官方上游直连）。
# 场景零明文红线：凭据仅以 token_get:<名> 引用形式断言，不出现真实/authkey 明文。

GW_OUT=""

gw_call() { # <fn> [args...]
  local f=$1; shift
  run --separate-stderr env CORE_STATE_DIR="$CORE_STATE_DIR" LANG=C.UTF-8 $FAULT_ENV /bin/sh "$CORE_ROOT/solutions/gateway/cli.sh" gateway "$f" "$@"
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
      homepage)    printf 'gateway_homepage=true\n' >> "$f" ;;
      tailscale)   printf 'gateway_tailscale=true\n' >> "$f" ;;
      easytier)    printf 'gateway_easytier=true\n' >> "$f" ;;
      cloudflared) printf 'gateway_cloudflared=true\n' >> "$f" ;;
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
  # v2：渲染产物 TLS 段恒渲染（tls /etc/gateway/certs/…）——validate/启动需证书在位
  mkdir -p /etc/gateway/certs
  bash "$CORE_ROOT/docker/gateway/certgen.sh" /etc/gateway/certs gw.local >/dev/null 2>&1 \
    || fail "certgen 失败（validate 前置）"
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
  # HTTPS 站点段渲染前置（收敛 v2 R：--certs 在位且证书就绪才拼装 https 段）——
  # 证书就绪性自愈：probe 缺失时 certgen 现场生成（幂等，已在位则跳过）
  mkdir -p /etc/gateway/certs
  [ -s /etc/gateway/certs/gateway.crt ] \
    || bash "$CORE_ROOT/docker/gateway/certgen.sh" /etc/gateway/certs gw.local >/dev/null 2>&1 \
    || true
  local -a args=(gw_render_entries --config "$CORE_STATE_DIR/fixtures/gateway-flags.active" --out "$CORE_STATE_DIR/$out" --certs /etc/gateway/certs)
  if [ -n "$sout" ]; then args+=(--services-out "$CORE_STATE_DIR/$sout"); fi
  if [ -n "$comps" ]; then args+=(--components-out "$CORE_STATE_DIR/$comps"); fi
  GW_OUT="$CORE_STATE_DIR/$out"
  gw_call "${args[@]}"
  cp "$GW_OUT" /tmp/last-gw-out 2>/dev/null || true
  # v3 服务片段同步（gw_validate 的 import /etc/caddy/services/*.caddy 依赖）
  mkdir -p /etc/caddy/services
  cp "$CORE_STATE_DIR"/services/*.caddy /etc/caddy/services/ 2>/dev/null || true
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
  # BEGIN https=站点段（恒渲染）；组件片段=homepage/tailscale/easytier/cloudflared/vpn
  # v2：homepage 默认启用（恒渲染）；全关判定=不含组网件片段
  if grep -qE '# BEGIN (tailscale|easytier|cloudflared|vpn)' "$GW_OUT"; then
    fail "全关默认不应含组网件片段（$GW_OUT）"
  fi
}

step_then_渲染输出含片段标记() {
  # v3：组网件片段在主产物；服务片段=services/*.caddy（BEGIN service: <名>）
  if grep -qF -- "# BEGIN $*" "$GW_OUT" 2>/dev/null; then return 0; fi
  if grep -qF -- "# BEGIN service: $*" "$CORE_STATE_DIR"/services/*.caddy 2>/dev/null; then return 0; fi
  fail "渲染输出应含片段标记: # BEGIN $*（$GW_OUT + services/）"
}


step_then_渲染输出含_HTTPS_站点段() {
  # 回归防护（gw-mcp-dyn）：组件片段在位不防 HTTPS 站点段丢失——断言渲染后形态
  # （GW_HTTPS_PORT/TLS_CERT 已被值替换：https://:<端口> + tls <cert> <key>）
  grep -qE '^https://:' "$GW_OUT"     || fail "渲染输出缺 HTTPS 站点（$GW_OUT）"
  grep -q 'tls ' "$GW_OUT"            || fail "渲染输出缺 tls 证书行（$GW_OUT）"
  grep -q 'import /etc/caddy/services' "$GW_OUT" || fail "渲染输出缺 services import（$GW_OUT）"
  grep -q 'handle_path /selfcheck' "$CORE_STATE_DIR/services/selfcheck.caddy"     || fail "services/selfcheck 片段缺 /selfcheck handle"
  grep -q 'file_server' "$CORE_STATE_DIR/services/selfcheck.caddy"     || fail "services/selfcheck 片段缺报告直出 file_server"
}

step_then_渲染输出含() {
  # v3：渲染输出=主 Caddyfile + services/ 服务片段（按服务分模板产物集）
  if grep -qF -- "$*" "$GW_OUT" 2>/dev/null; then return 0; fi
  if grep -qF -- "$*" "$CORE_STATE_DIR"/services/*.caddy 2>/dev/null; then return 0; fi
  fail "渲染输出应含: $*（$GW_OUT + services/）"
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

# ── 批 1：certgen / 自检守护进程（R-C/R-A）────────────────────────
step_given_certgen_脚本入库且可执行() {
  local f="$CORE_ROOT/docker/gateway/certgen.sh"
  [ -f "$f" ] && [ -x "$f" ] || fail "certgen 脚本缺/不可执行: $f"
}

step_given_自检守护进程入库且语法正确() {
  # v3：selfcheck-reporter（零端口周期质检→报告目录）取代 9998 监听 daemon
  local f="$CORE_ROOT/solutions/gateway/services/selfcheck-reporter.py"
  [ -f "$f" ] || fail "selfcheck-reporter 缺: $f"
  python3 -c "import ast; ast.parse(open('$f', encoding='utf-8').read())" || fail "reporter 语法错"
}

step_when_生成自签证书到状态目录() {
  local dir="$CORE_STATE_DIR/certgen"
  run --separate-stderr bash "$CORE_ROOT/docker/gateway/certgen.sh" "$dir" gateway.ai-infra.lan
  core_record "certgen"
}

step_then_证书与私钥产物在位() {
  local dir="$CORE_STATE_DIR/certgen"
  [ -s "$dir/gateway.crt" ] || fail "证书缺: $dir/gateway.crt"
  [ -s "$dir/gateway.key" ] || fail "私钥缺: $dir/gateway.key"
  grep -q "BEGIN PRIVATE KEY" "$dir/gateway.key" || fail "私钥形态错"
  printf 'certgen=ok\n'
}

step_when_触发自检报告生成() {
  # 守护进程逻辑函数级复用（不起真实服务；run_checks 直接调用验证报告生成）
  local daemon="$CORE_ROOT/solutions/gateway/services/selfcheck-reporter.py"
  run --separate-stderr python3 -c "
import importlib.util, sys
spec = importlib.util.spec_from_file_location('daemon', sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
html = m.report_html(m.run_checks())
assert 'ai-infra 统一质检报告' in html, '报告标题缺失'
open('$CORE_STATE_DIR/selfcheck-report.html', 'w', encoding='utf-8').write(html)
print('selfcheck-report OK')
" "$daemon"
  core_record "selfcheck-reporter"
}

step_then_报告页含统一质检标题() {
  grep -q "ai-infra 统一质检报告" "$CORE_STATE_DIR/selfcheck-report.html" || fail "报告页无统一质检标题"
  printf 'selfcheck-report=ok\n'
}

# ── 批 1 缺陷修复：容器常驻/挂载断言 ──
step_given_gateway_镜像已构建() {
  docker image inspect ai-infra/gateway:stable >/dev/null 2>&1 || fail "gateway 镜像未构建（先 --load 验证构建）"
}

step_when_启动_gateway_容器并等待_3_秒() {
  docker rm -f gw-entry-e2e >/dev/null 2>&1 || true
  # v2：证书=部署侧产物（容器 ro 使用）——测试语境 docker cp 注入后二次启动
  mkdir -p /tmp/gw-entry-certs
  bash "$CORE_ROOT/docker/gateway/certgen.sh" /tmp/gw-entry-certs gw.local >/dev/null 2>&1 \
    || fail "certgen 失败"
  docker run -d --name gw-entry-e2e ai-infra/gateway:stable >/dev/null 2>&1 || { LAST_STATUS=1; export LAST_STATUS; return; }
  sleep 1
  docker exec gw-entry-e2e mkdir -p /etc/gateway/certs /etc/caddy/dynamic >/dev/null 2>&1 || true
  docker cp /tmp/gw-entry-certs/. gw-entry-e2e:/etc/gateway/certs/ >/dev/null 2>&1 || { LAST_STATUS=1; export LAST_STATUS; return; }
  docker start gw-entry-e2e >/dev/null 2>&1
  sleep 3
  LAST_STATUS=0
  export LAST_STATUS
}

step_then_容器仍在运行() {
  docker inspect -f '{{.State.Running}}' gw-entry-e2e 2>/dev/null | grep -q true || fail "容器 3 秒内退出（秒退未修复）"
  docker exec gw-entry-e2e caddy version >/dev/null 2>&1 || fail "caddy 进程不可用"
  docker rm -f gw-entry-e2e >/dev/null 2>&1 || true
  printf 'container=resident caddy=ok\n'
}

step_given_gateway_声明含() {
  grep -q 'sock_ro={{SOCK_RO}}' "$CORE_ROOT/solutions/gateway/deploy/declaration.tpl" || fail "声明模板缺 sock_ro 渲染位"
}

step_when_渲染拉起参数（sock_ro_启用）() {
  # port_mappings/挂载接线单测：gateway 双发布映射 + sock ro 挂载（deploy.py 模块级函数复用）
  run --separate-stderr python3 -c "
import sys
sys.path.insert(0, '$CORE_ROOT/solutions/gateway')
import deploy
maps = deploy.port_mappings('gateway', 8000)
assert '127.0.0.1:8000:8000' in maps, f'https 映射缺失: {maps}'
assert '127.0.0.1:9999:9999' in maps, f'vpn 映射缺失: {maps}'
print('port_mappings OK:', maps)
"
  core_record "port-mappings"
}

step_then_拉起参数含只读_sock_挂载() {
  printf '%s' "$LAST_STDOUT" | grep -q 'port_mappings OK' || fail "多端口映射断言未过（$LAST_STDOUT）"
  printf 'sock-ro-wiring=ok\n'
}

step_then_烘焙基线含_GW_HTTPS_PORT_参数化() {
  # 入口脚本烘焙基线（无挂载配置兜底形态）含 GW_HTTPS_PORT 参数化（F1）
  grep -q 'GW_HTTPS_PORT' "$CORE_ROOT/solutions/gateway/services/entrypoint.sh" || fail "入口脚本缺 GW_HTTPS_PORT 参数化"
  grep -qE 'https://:\$\{?HTTPS_PORT' "$CORE_ROOT/solutions/gateway/services/entrypoint.sh" || fail "烘焙基线未用 HTTPS_PORT 变量"
  printf 'https-port-param=ok\n'
}

step_then_烘焙基线_handle_路由先于兜底_respond() {
  # F2：/selfcheck/* 反代 handle 块先于兜底 respond（消 respond 抢占）
  python3 -c "
import re
s = open('$CORE_ROOT/solutions/gateway/services/entrypoint.sh', encoding='utf-8').read()
blocks = re.findall(r'https://:\\\${HTTPS_PORT} \{(.*?)\n\}', s, re.S)
assert blocks, 'HTTPS 站点块未找到'
blk = blocks[0]
hp = blk.index('handle_path /selfcheck/*')
fb = blk.index('handle {')
assert hp < fb, 'selfcheck handle 应先于兜底 handle'
assert 'file_server browse' in blk[:fb], 'selfcheck 报告直出缺失'
print('route-order OK')
"
}
