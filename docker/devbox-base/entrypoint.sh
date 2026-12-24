#!/bin/sh
# docker/devbox-base/entrypoint.sh —— devbox 容器入口（阶段 C 计划式首启）
# 流程：PUID/PGID 归一（dev 用户）→ vi_plan/vi_apply（模板首启 + preserve 保护）→ gosu 降权执行
set -eu

PUID="${PUID:-1000}"
PGID="${PGID:-1000}"

# dev 用户归一（容器内与宿主隔离：仅容器内 uid/gid 对齐宿主指定值）
if ! getent passwd dev >/dev/null 2>&1; then
  groupadd -g "$PGID" dev 2>/dev/null || true
  useradd -m -u "$PUID" -g "$PGID" -s /bin/zsh dev 2>/dev/null || useradd -m -u "$PUID" -g "$PGID" dev
fi
groupmod -g "$PGID" dev 2>/dev/null || true
usermod -u "$PUID" -g "$PGID" dev 2>/dev/null || true
# uid/gid 变更后目录属主同步（幂等：属主已对齐则 no-op）
chown -R "$PUID:$PGID" /home/dev 2>/dev/null || true

# 模板首启：vi_plan/vi_apply（计划即唯一事实源；preserve 清单保护用户升级产物）
if [ -x /usr/lib/ai-infra/volume-init/init.sh ] && [ ! -f "$HOME/.ai-infra-vi-applied" ]; then
  /usr/lib/ai-infra/volume-init/init.sh vi_plan /opt/ai-infra/skel "$HOME" /opt/ai-infra/preserve.txt
  /usr/lib/ai-infra/volume-init/init.sh vi_apply /opt/ai-infra/skel "$HOME" /opt/ai-infra/preserve.txt
  touch "$HOME/.ai-infra-vi-applied"
fi

# gosu 降权执行
exec gosu dev "$@"
