#!/bin/bash
# features/steps/layers.bash —— 13 缓存层结构校验步骤（依赖 steps/core.bash 已加载）

LAYERS13="base sources core node python go java rust cli test debug monitor devbox-base"
LAYERS_DIR="$CORE_ROOT/docker"
FROM_ORDER="base sources core node python go java rust cli test debug monitor devbox-base"

layer_file() { # <层名> → Dockerfile 路径
  printf '%s\n' "$LAYERS_DIR/Dockerfile.$1"
}

# ── When ─────────────────────────────────────────────────────────
step_when_校验层文件() {
  local missing=""
  for l in $LAYERS13; do
    [ -f "$(layer_file "$l")" ] || missing="$missing $l"
  done
  if [ -n "$missing" ]; then
    fail "缺层 Dockerfile:$missing（目录 $LAYERS_DIR）"
  fi
  printf 'layers_files=%d\n' 13
}

step_when_校验层_FROM() {
  # 阶段 F ARG 化（D4/D23）：sources 起各层 ARG BUILD_BASE_REF（CI 传上游 registry
  # digest ref）+ FROM ${BUILD_BASE_REF}；本地缺省=登记制品 tag
  local bad=""
  grep -qE '^FROM ubuntu:26\.04@sha256:a8417def' "$(layer_file base)" \
    || bad="$bad base(ubuntu@sha256)"
  for pair in sources:base core:sources node:core python:core go:core java:core rust:core cli:core test:core debug:core monitor:core devbox-base:core; do
    local l=${pair%%:*} up=${pair#*:}
    local f; f=$(layer_file "$l")
    grep -q 'ARG BUILD_BASE_REF=' "$f" || bad="$bad $l(缺ARG)"
    grep -q 'FROM ${BUILD_BASE_REF}' "$f" || bad="$bad $l(FROM未模板化)"
  done
  if [ -n "$bad" ]; then
    fail "FROM 形态违规:$bad"
  fi
  printf 'from_form=arg-ok\n'
}

step_when_校验层登记() {
  local names from_seq i expect prev idx
  names=$(python3 - "$CORE_ROOT/config/image-registry.yaml" <<'PYEOF'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
layers = doc.get("layers", [])
print(",".join(e["name"] for e in layers))
PYEOF
)
  local count
  count=$(printf '%s' "$names" | awk -F',' '{print NF}')
  [ "$count" = 13 ] || fail "登记表 layers 应 13 层，实为 $count：$names"
  # 依赖序：from=ubuntu/base 之外必须先于本层出现
  i=0
  local order_ok=1
  local seen=""
  local IFS=','
  for e in $names; do
    unset IFS
    local f
    f=$(python3 - "$CORE_ROOT/config/image-registry.yaml" "$e" <<'PYEOF'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
for ent in doc.get("layers", []):
    if ent["name"] == sys.argv[2]:
        f = ent.get("from", "")
        print(f if isinstance(f, str) else "combo")
        break
PYEOF
)
    case $f in
      combo) : ;;          # 组合叠加（devbox-base 等多上游，顺序由构建编排保证）
      base|sources) : ;;   # 顶层（base 之上无依赖）
      ubuntu:26.04) : ;;   # base 的 from=基底（无依赖）
      *)
        case " $seen " in
          *" $f "*) : ;;
          *) order_ok=0 ;;
        esac
        ;;
    esac
    seen="$seen $e"
  done
  [ "$order_ok" = 1 ] || fail "登记表 layers from 链依赖序不正确：$names"
  printf 'layers_registered=13 order=ok\n'
}

step_when_校验层冒烟结构() {
  local l missing=""
  for l in $LAYERS13; do
    # 每层 Dockerfile 应含版本自检命令结构（--version / -V / version）
    grep -qE '(--version|-V|version)' "$(layer_file "$l")" \
      || missing="$missing $l"
  done
  if [ -n "$missing" ]; then
    fail "缺版本自检冒烟命令:$missing"
  fi
  printf 'smoke_struct=ok\n'
}

step_when_校验_gateway_声明模板() {
  local f="$CORE_ROOT/solutions/gateway/deploy/declaration.tpl"
  [ -f "$f" ] || fail "gateway 部署声明模板缺失: $f"
  grep -q 'host_port_https' "$f" || fail "模板缺 host_port_https（8000 宿主映射可配）"
  grep -q 'host_port_vpn' "$f" || fail "模板缺 host_port_vpn（9999 宿主映射可配）"
  grep -q 'gateway_homepage' "$f" || fail "模板缺组件开关渲染位（homepage D20）"
  grep -q 'caddyfile' "$f" || fail "模板缺 Caddyfile 产物挂载位（gw_render_entries 联动）"
  printf 'gateway_tpl=ok\n'
}
