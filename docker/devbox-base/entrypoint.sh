#!/bin/sh
# docker/devbox-base/entrypoint.sh —— devbox 容器入口（阶段 C 计划式首启）
# 流程：PUID/PGID 归一（dev 用户）→ vi_plan/vi_apply（模板首启 + preserve 保护）→ gosu 降权执行
set -eu

PUID="${PUID:-1000}"
PGID="${PGID:-1000}"

# dev 用户归一（收敛轮 2 项 1：按 UID 诊断幂等形态）
# 烘焙用户处置策略记录：镜像内烘焙 ubuntu(uid 1000)——目标 UID 已被占用 →
# 改名 dev 语义=继承式归一（usermod -l 改名+HOME 移动，保留原属主数据）；
# 目标 UID 空闲 → useradd 新建。
if getent passwd "$PUID" >/dev/null 2>&1; then
  # 目标 UID 已存在（烘焙用户如 ubuntu@1000）→ 继承式归一：改名 dev+HOME 移动
  existing=$(getent passwd "$PUID" | cut -d: -f1)
  existing_home=$(getent passwd "$PUID" | cut -d: -f6)
  if [ "$existing" != "dev" ]; then
    groupadd -g "$PGID" dev 2>/dev/null || true
    usermod -l dev -d /home/dev -m "$existing" 2>/dev/null ||       usermod -l dev -d /home/dev "$existing" 2>/dev/null || true
  fi
else
  # 目标 UID 空闲 → useradd 新建
  groupadd -g "$PGID" dev 2>/dev/null || true
  useradd -m -u "$PUID" -g "$PGID" -s /bin/zsh dev 2>/dev/null || useradd -m -u "$PUID" -g "$PGID" dev
fi
# 组归一（幂等：dev 组对齐 PGID）
groupmod -g "$PGID" dev 2>/dev/null || true
usermod -u "$PUID" -g "$PGID" dev 2>/dev/null || true
# uid/gid 变更后目录属主同步（幂等：属主已对齐则 no-op；烘焙 HOME 与新 HOME 双覆盖）
chown -R "$PUID:$PGID" /home/dev 2>/dev/null || true
[ -n "${existing_home:-}" ] && [ -d "$existing_home" ] && chown -R "$PUID:$PGID" "$existing_home" 2>/dev/null || true

# 模板首启：vi_plan/vi_apply（计划即唯一事实源；preserve 清单保护用户升级产物）
if [ -x /usr/lib/ai-infra/volume-init/init.sh ] && [ ! -f "$HOME/.ai-infra-vi-applied" ]; then
  /usr/lib/ai-infra/volume-init/init.sh vi_plan /opt/ai-infra/skel "$HOME" /opt/ai-infra/preserve.txt
  /usr/lib/ai-infra/volume-init/init.sh vi_apply /opt/ai-infra/skel "$HOME" /opt/ai-infra/preserve.txt
  touch "$HOME/.ai-infra-vi-applied"
fi

# gosu 降权执行
exec gosu dev "$@"
