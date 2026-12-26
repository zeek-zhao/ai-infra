# solutions/devbox-ssh/Dockerfile —— devbox-ssh 方案镜像骨架（首个方案，细节留方案里程碑）
#
# FROM base 按 digest 锁定（AGENTS.md 硬约束 4/5）：digest = 步骤 9 推送的
# ghcr.io/zeek-zhao/base:stable manifest（真实验证回读 sha256:53d79a46…）。
FROM ai-infra/devbox-base:stable

LABEL org.opencontainers.image.title="ai-infra devbox-ssh" \
      ai-infra.solution=devbox-ssh

# 端口真源：config/ports.yaml（devbox-ssh/sshd 2222 published:false）
ENV SSH_PORT=2222

# 收敛 R2/R3：三服务 supervisord 形态（与 docker/Dockerfile.devbox-ssh 对齐）
COPY docker/devbox-ssh/devbox-supervisor.conf /etc/supervisor/conf.d/devbox.conf
RUN apt-get update && apt-get install -y --no-install-recommends openssh-server supervisor \
    && mkdir -p /run/sshd /home/dev/.ssh \
    && sed -i 's/^#\?Port .*/Port 22/' /etc/ssh/sshd_config \
    && ssh-keygen -A

# entrypoint 脚本 COPY（base 层未含——e2e fixture 骨架自带；主链路=devbox-base 层）
COPY docker/devbox-ssh/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh

CMD ["/usr/local/bin/entrypoint.sh", "/usr/bin/supervisord", "-n", "-c", "/etc/supervisor/conf.d/devbox.conf"]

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

# 收敛 R2/R3：入口统一 devbox-base entrypoint（归一→supervisord 三服务）
# （旧覆盖 ENTRYPOINT sshd -D 移除——CMD supervisord 形态对齐主 Dockerfile）
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
