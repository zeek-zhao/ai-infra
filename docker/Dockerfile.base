# common/base/Dockerfile —— ai-infra 基底镜像首版（开工顺序步骤 9）
#
# 规则（AGENTS.md 硬约束 4/5/9）：
#   - FROM 仅引用实测锁定的 ubuntu:26.04 digest（config/image-registry.yaml）
#   - 下游制品 FROM base（或 image-registry.yaml 登记的下游制品），不跨层引用
#   - tag 纪律：stable / stable-<yyyymmdd>；缓存走 <artifact>-cache:buildkit 独立引用
# 构建入口（common/layered-build 引擎）：bld_build base <repo 根> common/base/Dockerfile
FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd

LABEL org.opencontainers.image.title="ai-infra base" \
      org.opencontainers.image.description="ai-infra 基底：通用底座 + 核心层" \
      org.opencontainers.image.source="https://github.com/zeek-zhao/ai-infra" \
      ai-infra.solution=base

ENV PUID=1000 \
    PGID=1000 \
    TZ=Asia/Shanghai \
    LANG=C.UTF-8

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
         dash bash ca-certificates tzdata locales \
    && rm -rf /var/lib/apt/lists/*

COPY common/core /usr/lib/ai-infra/core

ENTRYPOINT ["/bin/sh", "-c"]
