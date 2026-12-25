#!/bin/bash
# features/steps/magpie.bash —— magpie-gw 步骤（依赖 steps/core.bash 已加载）
#
# 被测对象：
#   - docker/Dockerfile.magpie-gw（官方二进制交付 + /data 卷 + volume-init 集成）
#   - docker/magpie-gw/install.sh（下载 + SHA256SUMS 校验安装器；file:// 夹具注入直测同一实现）
#   - config/image-registry.yaml（private 待 W9 声明 + 版本登记一致性）
# 镜像构建仅本地测试不入库（D23：推送只经 CI）。

MG_IMAGE_DEFAULT="ai-infra/magpie-gw:bdd"
MG_FIXTURES="$CORE_ROOT/features/magpie-gw/fixtures"
MG_FIX_VER="v0.0.0-fixture"

magpie_setup() {
  core_setup
  MG_IMAGE=${MG_IMAGE:-$MG_IMAGE_DEFAULT}
}

mg_registry_version() { # 登记表 magpie 版本（software: {magpie: "v…" 首段，截到全角括号前）
  sed -n 's/^.*software: {magpie: "\([0-9v][^"（(]*\).*/\1/p' \
    "$CORE_ROOT/config/image-registry.yaml" | head -1
}

# ── Given ────────────────────────────────────────────────────────
step_given_magpie_镜像已构建() {
  local ver
  ver=$(mg_registry_version)
  [ -n "$ver" ] || fail "登记表未解析到 magpie 版本"
  MG_VERSION=$ver
  run docker build --build-arg "MAGPIE_VERSION=$ver" \
      -t "$MG_IMAGE" -f "$CORE_ROOT/docker/Dockerfile.magpie-gw" "$CORE_ROOT"
  [ "$status" -eq 0 ] || fail "镜像构建失败（exit=$status）: $output"
}

# ── When ─────────────────────────────────────────────────────────
step_when_容器内运行_magpie_版本命令() {
  # 走镜像 ENTRYPOINT 全链（tini→entrypoint 播种→exec magpie）
  run docker run --rm "$MG_IMAGE" magpie --version
  core_record "mg_version"
}

step_when_以正夹具运行安装器() {
  MG_DEST_OK="$CORE_STATE_DIR/mg-install-ok"
  # MAGPIE_URL_BASE 注入 file:// 夹具：被测实现与 Dockerfile 完全同一脚本
  run env MAGPIE_URL_BASE="file://$MG_FIXTURES/ok" \
      MAGPIE_ASSET=magpie-cli-linux-amd64 \
      /bin/sh "$CORE_ROOT/docker/magpie-gw/install.sh" "$MG_FIX_VER" "$MG_DEST_OK"
  core_record "mg_install_ok"
}

step_when_以篡改夹具运行安装器() {
  # 篡改夹具：SHA256SUMS 声明值 ≠ 资产实际值（源头替换仿真）→ 校验必须拒绝
  MG_DEST_TAMPER="$CORE_STATE_DIR/mg-install-tamper"
  run env MAGPIE_URL_BASE="file://$MG_FIXTURES/tamper" \
      MAGPIE_ASSET=magpie-cli-linux-amd64 \
      /bin/sh "$CORE_ROOT/docker/magpie-gw/install.sh" "$MG_FIX_VER" "$MG_DEST_TAMPER"
  core_record "mg_install_tamper"
}

# ── Then ─────────────────────────────────────────────────────────
step_then_输出版本与登记一致() {
  # 容器内 `magpie --version` 输出形如 "magpie 0.1.7425"；与登记表版本（v 前缀）比对
  local want=${MG_VERSION#v}
  printf '%s' "$LAST_STDOUT" | grep -Eq "^magpie $want( |$)" \
    || fail "版本输出与登记不一致（登记 $MG_VERSION，输出: $LAST_STDOUT）"
}

step_then_镜像声明_data_卷() {
  docker inspect -f '{{json .Config.Volumes}}' "$MG_IMAGE" | grep -q '"/data"' \
    || fail "镜像未声明 /data 卷（Config.Volumes）"
}

step_then_容器内_data_目录在位可写且已播种() {
  # 默认 ENTRYPOINT 全链：首启 volume-init 播种种子（README）+ 卷内标记；运行用户可写
  run docker run --rm "$MG_IMAGE" /bin/sh -c \
    'test -d /data && test -w /data && test -f /data/README.txt && test -f /data/.ai-infra-vi-applied'
  [ "$status" -eq 0 ] || fail "/data 卷断言失败（exit=$status）: $output $stderr"
}

step_then_退出码非_0() {
  [ "$LAST_STATUS" -ne 0 ] || fail "预期非零退出，实际 0"
}

step_then_输出含校验失败标记() {
  printf '%s%s' "$LAST_STDOUT" "$LAST_STDERR" | grep -q "FAILED" \
    || fail "篡改夹具应触发 sha256sum FAILED 标记（stdout: $LAST_STDOUT / stderr: $LAST_STDERR）"
}

step_then_已落位_magpie_可执行() {
  [ -x "$MG_DEST_OK/magpie" ] || fail "未落位可执行 magpie: $MG_DEST_OK"
  local want
  want=$(cut -d' ' -f1 "$MG_FIXTURES/ok/$MG_FIX_VER/SHA256SUMS")
  printf '%s  %s\n' "$want" "$MG_DEST_OK/magpie" | sha256sum -c - >/dev/null 2>&1 \
    || fail "落位文件哈希与正夹具声明不一致"
}

step_then_登记表_private_待_W9_清单含() {
  local what=$1
  grep -Eq "candidates_private_pending_w9:.*${what}" "$CORE_ROOT/config/image-registry.yaml" \
    || fail "登记表 candidates_private_pending_w9 未含 ${what}"
}

step_then_登记表公开清单不含() {
  local what=$1
  if grep -Eq "artifacts_public:.*${what}" "$CORE_ROOT/config/image-registry.yaml"; then
    fail "登记表公开清单含 ${what}——违反 private 待 W9 声明（§7.5）"
  fi
}
