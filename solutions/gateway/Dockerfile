# solutions/gateway/Dockerfile —— gateway 组件化网关镜像（步骤 11）
#
# FROM base 按 digest 锁定（AGENTS.md 硬约束 4/5）：base:stable manifest
# digest = sha256:53d79a46…（步骤 9 推送回读）。
# 组件安装源（contracts/gateway.yaml settings，全部官方上游直连禁 mirror）：
#   caddy       官方 GitHub release 固定版本二进制（含 caddyfile 适配器）
#   tailscale   官方 pkgs.tailscale.com stable 直连 tarball
#   easytier    官方 GitHub release 固定版本二进制
#   cloudflared 官方 GitHub release 固定版本二进制
FROM ghcr.io/zeek-zhao/base@sha256:53d79a462352d8ccdf9041e0b704fd96d0adc70cc96a44dbba7767a7a71e0789

LABEL org.opencontainers.image.title="ai-infra gateway" \
      ai-infra.solution=gateway

# 下载工具（curl/unzip；base 无 curl）
RUN apt-get update \
    && apt-get install -y --no-install-recommends curl unzip     && rm -rf /var/lib/apt/lists/*

ARG CADDY_VERSION=2.10.0
ARG EASYTIER_VERSION=2.4.0
ARG CLOUDFLARED_VERSION=2025.6.1

# caddy：官方 GitHub release 二进制（含 caddyfile 适配器）
RUN curl -fsSL "https://github.com/caddyserver/caddy/releases/download/v${CADDY_VERSION}/caddy_${CADDY_VERSION}_linux_amd64.tar.gz" \
      | tar -xz -C /usr/local/bin caddy \
    && chmod 0755 /usr/local/bin/caddy \
    && caddy version

# cloudflared：官方 GitHub release 二进制
RUN curl -fsSL "https://github.com/cloudflare/cloudflared/releases/download/${CLOUDFLARED_VERSION}/cloudflared-linux-amd64" \
      -o /usr/local/bin/cloudflared \
    && chmod 0755 /usr/local/bin/cloudflared \
    && cloudflared --version

# easytier：官方 GitHub release 二进制
RUN curl -fsSL "https://github.com/EasyTier/EasyTier/releases/download/v${EASYTIER_VERSION}/easytier-linux-x86_64-${EASYTIER_VERSION}.zip" \
      -o /tmp/easytier.zip \
    && cd /tmp \
    && unzip -o easytier.zip easytier-linux-x86_64 \
    && mv easytier-linux-x86_64 /usr/local/bin/easytier \
    && chmod 0755 /usr/local/bin/easytier \
    && easytier --version || true \
    && rm -f /tmp/easytier.zip

# 核心层 + 渲染模板 + 引擎
COPY common/core /usr/lib/ai-infra/common/core
COPY common/render /usr/lib/ai-infra/common/render
COPY common/gateway /usr/lib/ai-infra/common/gateway
COPY solutions/gateway/templates /usr/lib/ai-infra/gateway/templates

ENV GATEWAY_TPL_DIR=/usr/lib/ai-infra/gateway/templates
