# solutions/gateway/gateway.sh —— 组件化网关功能层（shell 权威单实现；v3 平铺方案根）
#
# 契约：contracts/gateway.yaml（gateway@1.0.0，待需求方确认）。
# 复用 common/render（rnd_render 片段渲染，幂等）与 common/core（token_get 凭据
# 零明文引用、事件流），零重复实现。dash 兼容；凭据零明文（清单仅存
# token_get:<凭据名> 引用）。
#
# 启用集 KEY=VALUE：GATEWAY_HOMEPAGE/GATEWAY_TAILSCALE/GATEWAY_EASYTIER/
# GATEWAY_CLOUDFLARED/GATEWAY_VPN(exit-node|upstream)/SITE_DOMAIN/VPN_UPSTREAM

# 探测优先级：方案根平铺后 $0 唯一（CLI=cli.sh 同目录；v3 目录规整——
# solutions/gateway/ 两层深，共享库/模板回溯仓根 2×..）
_here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
TPL_DIR="${GW_TPL_DIR:-$_here/services/caddy}"
if [ ! -d "$TPL_DIR" ]; then
  TPL_DIR="$(CDPATH= cd -- "$TPL_DIR" 2>/dev/null && pwd)"
fi
# render.sh 约定 source 语境继承调用方 _here（消独立 $0 语境漂移），
# 故逐库前置 _here=库目录（common/render→common/core），sourcing 后还原本目录
_gw_lib="$(CDPATH= cd -- "$_here/../../common" && pwd)"
_gw_self="$_here"
_here="$_gw_lib/render"
# shellcheck source=../../common/render/render.sh
. "$_here/render.sh"
_here="$_gw_lib/core"
# shellcheck source=../../common/core/core.sh
. "$_here/core.sh"
_here="$_gw_self"
unset _gw_lib _gw_self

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
  # 收敛 v2：服务类静态开关废止（homepage 默认启用=固定拼装；mcp 等服务路由=
  # 容器内标签动态发现）；仅组网件开关保留（TAILSCALE/EASYTIER/CLOUDFLARED/VPN）
  local en_tailscale=false en_easytier=false en_cloudflared=false vpn_mode=""
  while IFS= read -r line; do
    case $line in
      gateway_tailscale=true) en_tailscale=true ;;
      gateway_easytier=true)  en_easytier=true ;;
      gateway_cloudflared=true) en_cloudflared=true ;;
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
  local https_port=$(_gw_var GW_HTTPS_PORT "443")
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
  rnd_render "$TPL_DIR/baseline.caddy.tpl" "$varsf" "$frag" >/dev/null
  # 启用组网件片段按固定顺序拼装（BEGIN/END 标记）——服务片段已按服务分模板
  # （services/ 双轨：静态轨部署侧渲染；route-sync 动态轨不在此）
  local comp
  for comp in tailscale easytier cloudflared vpn; do
    case $comp in
      tailscale)   [ "$en_tailscale" = true ] || continue ;;
      easytier)    [ "$en_easytier" = true ] || continue ;;
      cloudflared) [ "$en_cloudflared" = true ] || continue ;;
      vpn)         [ -n "$vpn_mode" ] || continue ;;
    esac
    local tplf="$TPL_DIR/$comp.caddy.tpl"
    [ "$comp" = vpn ] && tplf="$TPL_DIR/vpn-$vpn_mode.caddy.tpl"
    local frag_out="$CORE_STATE_DIR/gw-frag-$comp.caddy"
    rnd_render "$tplf" "$varsf" "$frag_out" >/dev/null
    { printf '\n'; cat "$frag_out"; printf '\n'; } >> "$frag"
    rm -f "$frag_out"
  done
  # R-C 全程 HTTPS：--certs（部署侧证书目录）在位且证书就绪才渲染 https 段
  # （tls 路径=容器内路径 GW_TLS_CERT/KEY 兜底，宿主产物经 certs ro 挂载可达；
  #   BDD 纯渲染语境（无 --certs）跳过 https——validate 无证书依赖）
  local tls_cert="${GW_TLS_CERT:-${certs_dir:-}/gateway.crt}"
  local tls_key="${GW_TLS_KEY:-${certs_dir:-}/gateway.key}"
  local tls_cert_probe="${certs_dir:-}/gateway.crt"
  if [ -n "${certs_dir:-}" ] && [ -s "$tls_cert_probe" ]; then
    printf 'TLS_CERT=%s\nTLS_KEY=%s\n' "$tls_cert" "$tls_key" >> "$varsf"
    # 追加渲染（rnd_render 覆盖写 $out——直写 $frag 会覆盖已拼装的基线/组件片段）
    local frag_out_https="$CORE_STATE_DIR/gw-frag-https.caddy"
    rnd_render "$TPL_DIR/https.caddy.tpl" "$varsf" "$frag_out_https" >/dev/null
    { printf '\n'; cat "$frag_out_https"; printf '\n'; } >> "$frag"
    rm -f "$frag_out_https"
    # v4 TS 门站点（条件拼装）：TS 官方证书对在位（tailscale cert 拉取产物）→
    # 渲染 TS 域名站点（Let's Encrypt 官方证书——浏览器零警告；SNI 按域名分发）
    local ts_cert_dir="${TS_CERT_DIR:-$(dirname -- "$tls_cert_probe")/certs-ts}"
    if [ -s "$ts_cert_dir/ts.crt" ] && [ -s "$ts_cert_dir/ts.key" ]; then
      local ts_dns_name=""
      local ts_json="$(dirname -- "$tls_cert_probe")/../reports/vpn/tailscale.json"
      [ -f "$ts_json" ] && ts_dns_name=$(python3 -c "
import json,sys
try:
    print(json.load(open('$ts_json')).get('dns_name',''))
except Exception:
    pass" 2>/dev/null || true)
      if [ -n "$ts_dns_name" ]; then
        printf 'TS_DNS_NAME=%s\nTS_CERT_FILE=%s\nTS_KEY_FILE=%s\n' \
          "$ts_dns_name" "$ts_cert_dir/ts.crt" "$ts_cert_dir/ts.key" >> "$varsf"
        local frag_out_ts="$CORE_STATE_DIR/gw-frag-ts.caddy"
        rnd_render "$TPL_DIR/ts-gate.caddy.tpl" "$varsf" "$frag_out_ts" >/dev/null
        { printf '\n'; cat "$frag_out_ts"; printf '\n'; } >> "$frag"
        rm -f "$frag_out_ts"
      fi
    fi
  fi

  cp -f "$frag" "$out"
  rm -f "$frag"
  # 按服务分模板（静态轨）：services/*.caddy.tpl → <out目录>/services/<名>.caddy
  # （部署编排整目录挂载容器内 /etc/caddy/services/——站点内 import 展开双轨）
  local svc_dir svc_tpl svc_name
  svc_dir="$(dirname -- "$out")/services"
  mkdir -p "$svc_dir"
  for svc_tpl in "$TPL_DIR"/selfcheck.caddy.tpl "$TPL_DIR"/homepage.caddy.tpl \
                 "$TPL_DIR"/logs.caddy.tpl "$TPL_DIR"/vpn.caddy.tpl; do
    [ -e "$svc_tpl" ] || continue
    svc_name=$(basename -- "$svc_tpl" .caddy.tpl)
    # v4.1：vpn 片段恒渲染（/vpn/ 管理页默认可达——需求方拍板 VPN 入口默认
    # 可见；二维码生成仍由 vpn-reporter 按组件启用态门控）
    rnd_render "$svc_tpl" "$varsf" "$svc_dir/$svc_name.caddy" >/dev/null
  done
  # 组件启动清单（凭据零明文：token_get:<凭据名> 引用）
  local mf="${comps_out:-$CORE_STATE_DIR/gw-components.env}"
  : > "$mf"
  [ "$en_tailscale" = true ] && printf 'TAILSCALE_AUTHKEY_SOURCE=token_get:TS_AUTHKEY\n' >> "$mf"
  [ "$en_cloudflared" = true ] && printf 'CLOUDFLARED_TOKEN_SOURCE=token_get:CF_KEY\n' >> "$mf"
  [ -n "$vpn_mode" ] && printf 'VPN_MODE=%s\n' "$vpn_mode" >> "$mf"
  core_emit_event INFO core.gateway - "入口渲染完成: $out（homepage=on tailscale=$en_tailscale easytier=$en_easytier cloudflared=$en_cloudflared vpn=${vpn_mode:-off}）"
  # 空产物检测（收敛轮 4 R-c：渲染产物 <50 字节即 CORE-FS-001 快速失败——消静默空配置；
  # 部署态 VER 探针 30s 失败回滚的根因即此处静默空产物——实证见 gw-final.log）
  if [ ! -s "$out" ] || [ "$(wc -c < "$out")" -lt 50 ]; then
    core_fail CORE-FS-001 "gw_render_entries 产物为空或过小（$(wc -c < "$out") 字节）——静默空配置快速失败"
    return $?
  fi
  # 未替换 {{VAR}} 占位残留检测（gw-mcp-dyn：比静默缺失更早暴露缺哪几个变量）
  leftover=$(grep -oE '\{\{[A-Za-z_][A-Za-z0-9_]*\}\}' "$out" 2>/dev/null | sort -u | tr '\n' ' ')
  if [ -n "$leftover" ]; then
    core_fail CORE-FS-001 "渲染产物存在未替换占位: $leftover"
    return $?
  fi
  for svc_caddy in "$svc_dir"/*.caddy; do
    [ -e "$svc_caddy" ] || continue
    leftover=$(grep -oE '\{\{[A-Za-z_][A-Za-z0-9_]*\}\}' "$svc_caddy" 2>/dev/null | sort -u | tr '\n' ' ')
    if [ -n "$leftover" ]; then
      core_fail CORE-FS-001 "服务片段 $(basename -- "$svc_caddy") 存在未替换占位: $leftover"
      return $?
    fi
  done
  printf 'entries=%s\n' "$out"
  if [ -n "$sout" ]; then
    rnd_render "$TPL_DIR/../homepage/services.yaml.tpl" "$varsf" "$sout" >/dev/null
    printf 'services_out=%s\n' "$sout"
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
      /bin/sh "$_here/cli.sh" gateway gw_validate "$cfg" >/dev/null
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
