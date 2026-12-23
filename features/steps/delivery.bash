#!/bin/bash
# features/steps/delivery.bash —— 7 交付镜像结构校验步骤（依赖 steps/core.bash 已加载）

DELIVERY7="devbox-ssh devbox-ssh-plus devbox-dsh gateway mcp-gw magpie-gw deploy-kit"
DELIVERY_DIR="$CORE_ROOT/docker"

dl_file() { printf '%s\n' "$DELIVERY_DIR/Dockerfile.$1"; }

# ── When ─────────────────────────────────────────────────────────
step_when_校验交付镜像文件() {
  local missing=""
  for d in $DELIVERY7; do
    [ -f "$(dl_file "$d")" ] || missing="$missing $d"
  done
  if [ -n "$missing" ]; then
    fail "缺交付镜像 Dockerfile:$missing（目录 $DELIVERY_DIR）"
  fi
  printf 'delivery_files=7\n'
}

step_when_校验交付镜像_FROM() {
  # 语义：存在 ghcr base digest 锁定或登记制品 ai-infra/<制品>:stable 的 FROM；
  # builder 阶段（node:24-slim 官方预处理）与内部 stage（runtime-base）放行
  local d bad="" ok_from builder
  for d in $DELIVERY7; do
    f=$(dl_file "$d")
    ok_from=$(grep -cE '^FROM (ghcr\.io/[a-z0-9./{}_-]+(:stable)?(@sha256:[0-9a-f]{64})?|ai-infra/[a-z0-9-]+:stable|\$\{BUILD_BASE_REF\})' "$f" || true)
    builder=$(grep -cE '^FROM node:24-slim' "$f" || true)
    arg_form=$(grep -c 'ARG BUILD_BASE_REF=' "$f" || true)
    if [ "${ok_from:-0}" -eq 0 ] && [ "${arg_form:-0}" -eq 0 ]; then
      fail "交付镜像 $d 缺合格 FROM（ghcr base@sha256 / ai-infra 登记制品 tag / ARG BUILD_BASE_REF）"
    fi
  done
  printf 'from_form=ok\n'
}

step_when_校验交付登记() {
  local names def_ok
  names=$(python3 - "$CORE_ROOT/config/image-registry.yaml" <<'PYEOF'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print(",".join(e["name"] for e in doc.get("artifacts", [])))
PYEOF
)
  local count
  count=$(printf '%s' "$names" | awk -F',' '{print NF}')
  [ "$count" = 7 ] || fail "登记表 artifacts 应 7 项，实为 $count：$names"
  local d
  for d in $DELIVERY7; do
    grep -qw "name: $d" "$CORE_ROOT/config/image-registry.yaml" \
      || fail "登记表缺 artifacts: $d"
    local def_line
    def_line=$(awk -v n="$d" '$0 ~ "name: "n"( |,|$)" {f=1} f && /def: docker\// {print; exit} f && /^  - name:/ && $0 !~ "name: "n {exit}' "$CORE_ROOT/config/image-registry.yaml")
    [ -n "$def_line" ] || fail "登记表 $d 缺 def: docker/ 路径"
  done
  printf 'delivery_registered=7\n'
}

step_when_校验交付冒烟结构() {
  local d missing=""
  for d in $DELIVERY7; do
    grep -qE '(--version|-V|version|sshd -t|smoke-ok)' "$(dl_file "$d")" \
      || missing="$missing $d"
  done
  if [ -n "$missing" ]; then
    fail "缺版本自检冒烟命令:$missing"
  fi
  printf 'delivery_smoke_struct=ok\n'
}

