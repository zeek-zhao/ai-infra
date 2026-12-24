# common/gateway/gateway.sh —— 组件化网关（功能层，shell 权威单实现）
#
# 契约：contracts/gateway.yaml（gateway@1.0.0，待需求方确认）。
# 复用 common/render（rnd_render 片段渲染，幂等）与 common/core（token_get 凭据
# 零明文引用、事件流），零重复实现。dash 兼容；凭据零明文（清单仅存
# token_get:<凭据名> 引用）。
#
# 启用集 KEY=VALUE：GATEWAY_HOMEPAGE/GATEWAY_TAILSCALE/GATEWAY_EASYTIER/
# GATEWAY_CLOUDFLARED/GATEWAY_VPN(exit-node|upstream)/SITE_DOMAIN/VPN_UPSTREAM

# 探测优先级：cwd 仓库布局（本地 bash source 开发）→ $0（部署编排 $0=CLI_GW）
_here=""
if [ -f "common/gateway/gateway.sh" ] && [ -f "common/core/core.sh" ]; then
  _here=$(CDPATH= cd -- "common/gateway" && pwd)
elif [ -f "$(dirname -- "$0")/../core/core.sh" ]; then
  _here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
fi
[ -n "$_here" ] || _here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
TPL_DIR="${GW_TPL_DIR:-$_here/../../docker/gateway/templates}"
if [ ! -d "$TPL_DIR" ]; then
  TPL_DIR="$(CDPATH= cd -- "$TPL_DIR" 2>/dev/null && pwd)"
fi
. "$_here/../render/render.sh"
# shellcheck source=../core/core.sh
. "$_here/../core/core.sh"

_gw_var() { # <key> <default>
  eval "printf '%s' \"\${$1:-$2}\""
}

# ── gw_render_entries ────────────────────────────────────────────
gw_render_entries() { # --config F --out O [--services-out S] [--components-out C]
  local cfg="" out="" sout="" comps_out=""
  while [ $# -gt 0 ]; do
    case $1 in
      --config)       cfg=$2; shift 2 ;;
      --out)          out=$2; shift 2 ;;
      --services-out)  sout=$2; shift 2 ;;
      --certs)         certs_dir=$2; shift 2 ;;
      --components-out) comps_out=$2; shift 2 ;;
      *)              shift ;;
    esac
  done
  if [ -z "$cfg" ] || [ -z "$out" ] || [ ! -f "$cfg" ]; then
    core_fail CORE-FS-001 "启用集文件不可读: $cfg"
    return $?
  fi
  # 读启用集与变量（SITE_DOMAIN/VPN_UPSTREAM 可覆盖）
  local site_domain vpn_upstream
  site_domain=$(_gw_var SITE_DOMAIN "gateway.lan")
  vpn_upstream=$(_gw_var VPN_UPSTREAM "127.0.0.1:9000")
  while IFS= read -r line; do
    case $line in
      ''|\#*) continue ;;
      SITE_DOMAIN=*)  site_domain=${line#SITE_DOMAIN=} ;;
      VPN_UPSTREAM=*) vpn_upstream=${line#VPN_UPSTREAM=} ;;
    esac
  done < "$cfg"
  local en_homepage=false en_tailscale=false en_easytier=false en_cloudflared=false en_mcp=false vpn_mode=""
  while IFS= read -r line; do
    case $line in
      gateway_homepage=true)  en_homepage=true ;;
      gateway_tailscale=true) en_tailscale=true ;;
      gateway_easytier=true)  en_easytier=true ;;
      gateway_cloudflared=true) en_cloudflared=true ;;
      gateway_mcp=on)          en_mcp=true ;;
      GATEWAY_VPN=*) vpn_mode=${line#GATEWAY_VPN=} ;;
    esac
  done < "$cfg"
  case $vpn_mode in
    ""|exit-node|upstream) ;;
    *)
      core_fail DK-CMP-001 "GATEWAY_VPN 值非法: $vpn_mode（仅 exit-node|upstream）"
      return $?
      ;;
  esac
  # 渲染变量（同源：片段与 services.yaml 共用；GW_HTTPS_PORT 参数化 https 站点）
  local https_port=$(_gw_var GW_HTTPS_PORT "8000")
  while IFS= read -r line; do
    case $line in
      gw_https_port=*) https_port=${line#gw_https_port=} ;;
    esac
  done < "$cfg"
  local varsf="$CORE_STATE_DIR/gw-vars.env"
  {
    printf 'SITE_DOMAIN=%s\n' "$site_domain"
    printf 'PORT_HOMEPAGE=3000\n'
    printf 'VPN_UPSTREAM=%s\n' "$vpn_upstream"
    printf 'GW_HTTPS_PORT=%s\n' "$https_port"
  } > "$varsf"
  mkdir -p "$(dirname -- "$out")"
  local frag="$CORE_STATE_DIR/gw-frag.caddy"
  # 基线（全关默认=纯局域网 Caddy 基线）
  rnd_render "$TPL_DIR/caddy/baseline.caddy.tpl" "$varsf" "$frag" >/dev/null
  # 启用组件片段按固定顺序拼装（BEGIN/END 标记）
  local comp
  for comp in tailscale easytier cloudflared vpn homepage; do
    case $comp in
      tailscale)   [ "$en_tailscale" = true ] || continue ;;
      easytier)    [ "$en_easytier" = true ] || continue ;;
      cloudflared) [ "$en_cloudflared" = true ] || continue ;;
      vpn)         [ -n "$vpn_mode" ] || continue ;;
      homepage)    [ "$en_homepage" = true ] || continue ;;
    esac
    local tplf="$TPL_DIR/caddy/$comp.caddy.tpl"
    [ "$comp" = vpn ] && tplf="$TPL_DIR/caddy/vpn-$vpn_mode.caddy.tpl"
    local frag_out="$CORE_STATE_DIR/gw-frag-$comp.caddy"
    rnd_render "$tplf" "$varsf" "$frag_out" >/dev/null
    { printf '\n'; cat "$frag_out"; printf '\n'; } >> "$frag"
    rm -f "$frag_out"
  done
  # G+MCP 组合（批 4）：GATEWAY_MCP=on → mcp 片段拼装（/mcp/* 反代 mcp-gw:8888；默认关）
  if [ "$en_mcp" = true ]; then
    local frag_out_mcp="$CORE_STATE_DIR/gw-frag-mcp.caddy"
    rnd_render "$TPL_DIR/caddy/mcp.caddy.tpl" "$varsf" "$frag_out_mcp" >/dev/null
    { printf '\n'; cat "$frag_out_mcp"; printf '\n'; } >> "$frag"
    rm -f "$frag_out_mcp"
  fi

  # R-C 全程 HTTPS：certgen 产物在位（GW_TLS_CERT/GW_TLS_KEY 注入=容器内路径——
  # Caddyfile tls 引用容器内路径，宿主产物经 certs 挂载可达；--certs=宿主视角仅校验）
  local tls_cert="${GW_TLS_CERT:-${certs_dir:-}/gateway.crt}"
  local tls_key="${GW_TLS_KEY:-${certs_dir:-}/gateway.key}"
  local tls_cert_probe="${certs_dir:-}/gateway.crt"
  if [ -z "${certs_dir:-}" ] || [ -s "$tls_cert_probe" ]; then
    printf 'TLS_CERT=%s\nTLS_KEY=%s\n' "$tls_cert" "$tls_key" >> "$varsf"
    rnd_render "$TPL_DIR/caddy/https.caddy.tpl" "$varsf" "$frag" >/dev/null
  fi

  cp -f "$frag" "$out"
  rm -f "$frag"
  # 组件启动清单（凭据零明文：token_get:<凭据名> 引用）
  local mf="${comps_out:-$CORE_STATE_DIR/gw-components.env}"
  : > "$mf"
  [ "$en_tailscale" = true ] && printf 'TAILSCALE_AUTHKEY_SOURCE=token_get:TS_AUTHKEY\n' >> "$mf"
  [ "$en_cloudflared" = true ] && printf 'CLOUDFLARED_TOKEN_SOURCE=token_get:CF_KEY\n' >> "$mf"
  [ -n "$vpn_mode" ] && printf 'VPN_MODE=%s\n' "$vpn_mode" >> "$mf"
  core_emit_event INFO core.gateway - "入口渲染完成: $out（homepage=$en_homepage tailscale=$en_tailscale easytier=$en_easytier cloudflared=$en_cloudflared vpn=${vpn_mode:-off}）"
  # 空产物检测（收敛轮 4 R-c：渲染产物 <50 字节即 CORE-FS-001 快速失败——消静默空配置；
  # 部署态 VER 探针 30s 失败回滚的根因即此处静默空产物——实证见 gw-final.log）
  if [ ! -s "$out" ] || [ "$(wc -c < "$out")" -lt 50 ]; then
    core_fail CORE-FS-001 "gw_render_entries 产物为空或过小（$(wc -c < "$out") 字节）——静默空配置快速失败"
    return $?
  fi
  printf 'entries=%s\n' "$out"
  if [ -n "$sout" ]; then
    if [ "$en_homepage" = true ]; then
      rnd_render "$TPL_DIR/homepage/services.yaml.tpl" "$varsf" "$sout" >/dev/null
      printf 'services_out=%s\n' "$sout"
    else
      printf 'services_out=\n'
    fi
  fi
  return 0
}

# ── gw_validate ──────────────────────────────────────────────────
gw_validate() { # <config>
  local cfg="${1:-}"
  if [ -z "$cfg" ] || [ ! -f "$cfg" ]; then
    core_fail CORE-NET-001 "caddy 二进制或配置不可得: $cfg"
    return $?
  fi
  if ! command -v caddy >/dev/null 2>&1; then
    core_fail CORE-NET-001 "caddy 二进制不可得（未安装）"
    return $?
  fi
  caddy validate --config "$cfg" --adapter caddyfile >/dev/null 2>&1
  rc=$?
  if [ "$rc" -ne 0 ]; then
    core_fail DK-CMP-001 "Caddy 配置校验失败: $cfg"
    return $?
  fi
  core_emit_event INFO core.gateway - "Caddy 配置校验通过: $cfg"
  printf 'validated=%s\n' "$cfg"
  return 0
}

# ── gw_component_start / gw_component_stop ───────────────────────
gw_component_start() { # <component> [config]
  local comp="${1:-}" cfg="${2:-}"
  if [ -z "$comp" ]; then
    printf 'gw_component_start: 组件名缺失\n' >&2
    return 1
  fi
  case $comp in
    caddy)
      if [ -z "$cfg" ] || [ ! -f "$cfg" ]; then
        core_fail CORE-NET-001 "caddy 配置不可得: $cfg"
        return $?
      fi
      /bin/sh "$_here/../gateway/cli.sh" gw_validate "$cfg" >/dev/null
      rc=$?
      if [ "$rc" -ne 0 ]; then
        return "$rc"
      fi
      # 基线全局块 admin off 会禁用 admin API（caddy start/stop 依赖它），
      # 故用 nohup caddy run 后台化 + 进程名过滤管理（红线合规）
      nohup caddy run --config "$cfg" --adapter caddyfile >/dev/null 2>&1 &
      sleep 1
      if ! pgrep -f 'caddy run' >/dev/null 2>&1; then
        core_fail CORE-NET-001 "caddy 启动失败"
        return $?
      fi
      core_emit_event INFO core.gateway - "组件已启动: caddy"
      printf 'component=caddy\npid=%s\n' "$(pgrep -f 'caddy run' | head -n 1)"
      return 0
      ;;
    tailscale|easytier|cloudflared|sing-box)
      # 真实联机认证留部署时凭据启用（contracts/gateway.yaml 规则 5）；
      # 凭据经 token_get 零明文引用，此处仅校验二进制可得性
      if ! command -v "$comp" >/dev/null 2>&1; then
        core_fail CORE-NET-001 "组件二进制不可得: $comp"
        return $?
      fi
      printf 'component=%s\n' "$comp"
      return 0
      ;;
    *)
      core_fail CORE-NET-001 "不支持组件: $comp"
      return $?
      ;;
  esac
}

gw_component_stop() { # <component>
  local comp="${1:-}"
  if [ -z "$comp" ]; then
    printf 'gw_component_stop: 组件名缺失\n' >&2
    return 1
  fi
  case $comp in
    caddy)
      pkill -f 'caddy run' 2>/dev/null || true
      core_emit_event INFO core.gateway - "组件已停止: caddy（幂等）"
      printf 'component=caddy\n'
      return 0
      ;;
    tailscale|easytier|cloudflared|sing-box)
      pkill -f "^$comp" 2>/dev/null || true
      printf 'component=%s\n' "$comp"
      return 0
      ;;
    *)
      core_fail CORE-NET-001 "不支持组件: $comp"
      return $?
      ;;
  esac
}
