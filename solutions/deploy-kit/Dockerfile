# solutions/deploy-kit/Dockerfile —— 部署套件镜像骨架（整合里程碑）
#
# FROM base 按 digest 锁定（AGENTS.md 硬约束 4/5）。
# 套件侧依赖：python3（编排）、python3-yaml（config/render 生态）、
# docker CLI + compose 插件（拉起与 PF-06）、git（备份仓通道）。
FROM ghcr.io/zeek-zhao/base@sha256:53d79a462352d8ccdf9041e0b704fd96d0adc70cc96a44dbba7767a7a71e0789

LABEL org.opencontainers.image.title="ai-infra deploy-kit" \
      ai-infra.solution=deploy-kit

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
         python3 python3-yaml docker.io docker-compose-v2 git \
    && rm -rf /var/lib/apt/lists/*

COPY common /usr/lib/ai-infra/common
COPY scripts /usr/lib/ai-infra/scripts
COPY solutions/devbox-ssh /usr/lib/ai-infra/solutions/devbox-ssh
COPY solutions/deploy-kit/DEPLOY /usr/local/bin/DEPLOY
RUN chmod 0755 /usr/local/bin/DEPLOY

# 部署根挂载点（非交互全默认即部署到 /root/ai-infra）
ENV DEPLOY_ROOT=/root/ai-infra

ENTRYPOINT ["/usr/local/bin/DEPLOY"]
