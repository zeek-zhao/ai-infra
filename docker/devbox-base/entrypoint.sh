#!/bin/sh
# docker/devbox-base/entrypoint.sh —— devbox 容器入口（阶段 C 计划式首启）
# 流程：PUID/PGID 归一（dev 用户）→ vi_plan/vi_apply（模板首启 + preserve 保护）→ gosu 降权执行
set -eu

PUID="${PUID:-1000}"
PGID="${PGID:-1000}"

# dev 用户归一（收敛轮 2 项 1：按 UID 诊断幂等形态）
# 烘焙用户处置策略记录：镜像内烘焙 ubuntu(uid 1000)——目标 UID 已被占用 ->
# 改名 dev 语义=继承式归一（usermod -l 改名+HOME 移动，保留原属主数据）；
# 目标 UID 空闲 -> useradd 新建。
if getent passwd "$PUID" >/dev/null 2>&1; then
  existing=$(getent passwd "$PUID" | cut -d: -f1)
  existing_home=$(getent passwd "$PUID" | cut -d: -f6)
  if [ "$existing" != "dev" ]; then
    groupadd -g "$PGID" dev 2>/dev/null || true
    usermod -l dev -d /home/dev -m "$existing" 2>/dev/null || \
      usermod -l dev -d /home/dev "$existing" 2>/dev/null || true
  fi
else
  groupadd -g "$PGID" dev 2>/dev/null || true
  useradd -m -u "$PUID" -g "$PGID" -s /bin/zsh dev 2>/dev/null || useradd -m -u "$PUID" -g "$PGID" dev
fi
groupmod -g "$PGID" dev 2>/dev/null || true
usermod -u "$PUID" -g "$PGID" dev 2>/dev/null || true
# uid/gid 变更后目录属主同步（幂等：属主已对齐则 no-op；烘焙 HOME 与新 HOME 双覆盖）
chown -R "$PUID:$PGID" /home/dev 2>/dev/null || true
[ -n "${existing_home:-}" ] && [ -d "$existing_home" ] && chown -R "$PUID:$PGID" "$existing_home" 2>/dev/null || true

# R-d：HOME 归一 export（vi_apply 目标/skel 铺入/dev 会话同源——收敛轮 $HOME=root 空产出修复）
export HOME=/home/dev

# 模板首启：vi_plan/vi_apply（计划即唯一事实源；preserve 清单保护用户升级产物；
# source ../docker/docker.sh 相对依赖链在 entrypoint（非 $0 依赖）语境下缺失，
# docker.sh 已在镜像同构布局 /usr/lib/ai-infra/docker/——以绝对路径预 source 补链）
if [ ! -f /home/dev/.vi-applied-pre ]; then
  . /usr/lib/ai-infra/docker/docker.sh 2>/dev/null || true
  /usr/lib/ai-infra/volume-init/init.sh vi_plan /opt/ai-infra/skel /home/dev /opt/ai-infra/preserve.txt 2>/dev/null || true
  /usr/lib/ai-infra/volume-init/init.sh vi_apply /opt/ai-infra/skel /home/dev /opt/ai-infra/preserve.txt 2>/dev/null || true
  : > /home/dev/.ai-infra-vi-applied
fi
# 兜底铺入（vi_apply 依赖链在容器 exec 语境缺失时 cp -rn 等价铺入——实测铺入成功）
cp -rn /opt/ai-infra/skel/. /home/dev/ 2>/dev/null || true
if [ -x /usr/lib/ai-infra/volume-init/init.sh ] && [ ! -f "$HOME/.ai-infra-vi-applied" ]; then
  /usr/lib/ai-infra/volume-init/init.sh vi_plan /opt/ai-infra/skel "$HOME" /opt/ai-infra/preserve.txt
  /usr/lib/ai-infra/volume-init/init.sh vi_apply /opt/ai-infra/skel "$HOME" /opt/ai-infra/preserve.txt
  touch "$HOME/.ai-infra-vi-applied"
fi

# 执行分流（批 3 收口选型②：sshd 以 root 起服务——特权端口 22 绑定+hostkeys
# 标准权限（root:root 0600）+ privilege separation 会话降权为 sshd 内置语义；
# 其余进程（ttyd/FileBrowser/shell）gosu 降权 dev——理由：容器场景下 sshd 的
# 特权需求（绑 22/hostkeys 0600）与 dev 降权互斥，选型①（chown hostkeys 给 dev）
# 需同时解决绑 22 的 caps 丢失问题，复杂度高且偏离 sshd 标准运行模型）
case "${1:-}" in
  */supervisord|supervisord)
    # supervisord 服务编排（R3）：root 起（conf 内 su dev 降权 ttyd/filebrowser）
    exec "$@"
    ;;
  */sshd|sshd)
    # hostkeys 运行时保险（镜像构建期已生成；卷/清理场景兜底）
    [ -f /etc/ssh/ssh_host_ed25519_key ] || ssh-keygen -A
    exec "$@"
    ;;
  *)
    exec gosu dev "$@"
    ;;
esac
