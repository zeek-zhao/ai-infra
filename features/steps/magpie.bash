#!/bin/bash
# features/steps/magpie.bash —— magpie-gw 步骤（依赖 steps/core.bash 已加载）
#
# 被测对象（v2.2.0 自建形态，需求方 2026-12-27 批准）：
#   - docker/Dockerfile.magpie-gw（官方基底 digest 锁定 BUILD_BASE_REF + Bun + 7 插件烘焙
#     + 构建期冒烟；入口继承官方件 /magpie）
#   - config/image-registry.yaml（magpie-gw from=magpie-upstream / 随交付公开 / 版本口径）
# 旧二进制安装形态退役（install.sh/entrypoint/seed/fixtures 移除）。
# 镜像构建仅本地测试不入库（D23：推送只经 CI）。

MG_IMAGE_DEFAULT="ai-infra/magpie-gw:bdd"

# 烘焙插件断言清单（与 Dockerfile 烘焙一一对应）
MG_PLUGINS="opencode-zen-free-auth opencode-zcode-auth opencode-workbuddy-auth opencode-trae-auth opencode-zed-auth page-usage"

magpie_setup() {
  core_setup
  MG_IMAGE=${MG_IMAGE:-$MG_IMAGE_DEFAULT}
}

# ── Given ────────────────────────────────────────────────────────
step_given_magpie_镜像已构建() {
  # 官方基底 digest 锁定由 Dockerfile ARG 默认值承载（nightly 检测/CI 注入为运行时通道，
  # BDD 本地构建走默认锁定值）；构建仅本地测试不入库（D23）
  run docker build -t "$MG_IMAGE" -f "$CORE_ROOT/docker/Dockerfile.magpie-gw" "$CORE_ROOT"
  [ "$status" -eq 0 ] || fail "镜像构建失败（exit=$status）: $output"
}

# ── When ─────────────────────────────────────────────────────────
step_when_容器内运行_magpie_版本命令() {
  # 官方入口 /magpie（自建镜像继承）；--version 直读二进制
  run docker run --rm --entrypoint /magpie "$MG_IMAGE" --version
  core_record "mg_version"
}

# ── Then ─────────────────────────────────────────────────────────
step_then_输出版本为官方格式() {
  # 口径：跟随官方最新稳定版（不钉具体版本号）；输出形如 "magpie v0.1.7760"
  printf '%s' "$LAST_STDOUT" | grep -Eq "^magpie v[0-9]+\.[0-9]+\.[0-9]+( |$)" \
    || fail "版本输出非官方格式（输出: $LAST_STDOUT）"
}

step_then_插件清单含_6_个_npm_社区件() {
  run docker run --rm --entrypoint /magpie "$MG_IMAGE" plugin list
  [ "$status" -eq 0 ] || fail "plugin list 失败（exit=$status）: $output"
  local p
  for p in $MG_PLUGINS; do
    printf '%s' "$output" | grep -q "@magpie-community/$p" \
      || fail "插件烘焙缺失: @magpie-community/$p"
  done
}

step_then_插件清单含_OFM_插件() {
  # mu-zi-lee/magpie-our-free-model（path 烘焙，注册名=固定路径）
  printf '%s' "$output" | grep -qE '(magpie-our-free-model|/opt/magpie-our-free-model)' \
    || fail "插件烘焙缺失: OFM（magpie-our-free-model）"
}

step_then_登记表_private_待_W9_清单不含() {
  local what=$1
  grep -Eq "candidates_private_pending_w9:.*${what}" "$CORE_ROOT/config/image-registry.yaml" \
    && fail "登记表 candidates_private_pending_w9 仍含 ${what}——违反 §8.1 随交付公开"
}

step_then_登记表公开清单含() {
  local what=$1
  grep -Eq "artifacts_public:.*${what}" "$CORE_ROOT/config/image-registry.yaml" \
    || fail "登记表 artifacts_public 未含 ${what}（§8.1 随交付公开）"
}
