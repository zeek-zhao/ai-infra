# solutions/devbox-ssh/Dockerfile —— devbox-ssh 方案镜像骨架（首个方案，细节留方案里程碑）
#
# FROM base 按 digest 锁定（AGENTS.md 硬约束 4/5）：digest = 步骤 9 推送的
# ghcr.io/zeek-zhao/base:stable manifest（真实验证回读 sha256:53d79a46…）。
FROM ghcr.io/zeek-zhao/base@sha256:53d79a462352d8ccdf9041e0b704fd96d0adc70cc96a44dbba7767a7a71e0789

LABEL org.opencontainers.image.title="ai-infra devbox-ssh" \
      ai-infra.solution=devbox-ssh

# 端口真源：config/ports.yaml（devbox-ssh/sshd 2222 published:false）
ENV SSH_PORT=2222

RUN apt-get update \
    && apt-get install -y --no-install-recommends openssh-server \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /run/sshd \
    && ssh-keygen -A \
    && sed -i 's/^#\?Port .*/Port 2222/' /etc/ssh/sshd_config \
    && grep -q '^Port 2222' /etc/ssh/sshd_config

COPY deploy/sshd-init /usr/local/bin/sshd-init
RUN chmod 0755 /usr/local/bin/sshd-init

EXPOSE 2222

# 覆盖 base 的 ENTRYPOINT（/bin/sh -c）：sshd 必须前台运行，否则容器秒退
ENTRYPOINT ["/usr/sbin/sshd", "-D", "-e"]
