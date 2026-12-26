#!/bin/sh
# docker/devbox-base/entrypoint.sh —— devbox 容器入口（阶段 C 计划式首启）
# 流程：PUID/PGID 归一（dev 用户）→ vi_plan/vi_apply（模板首启 + preserve 保护）→ gosu 降权执行
# 收敛 R2 调试追踪：set -x 全量 trace 入容器日志（ENTRYPOINT_TRACE=0 关闭——
# 定位 exit 2 静默失败命令实证；修复后默认关闭保留关键日志行）
if [ "${ENTRYPOINT_TRACE:-0}" = "1" ]; then
  set -x
fi
set -eu
echo "[entrypoint] start PUID=$PUID PGID=$PGID CMD=$*"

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
# VOLUME 匿名卷初始化属主 root（copy-on-first-run 不改属主）——chown 失败兜底：
# 容器单用户场景 chmod 开放安全（/home/dev 仅 dev 可达）
if [ "$(stat -c %u /home/dev 2>/dev/null)" != "$PUID" ]; then
  chmod -R a+rwX /home/dev 2>/dev/null || true
fi

# R-d：HOME 归一 export（vi_apply 目标/skel 铺入/dev 会话同源——收敛轮 $HOME=root 空产出修复）
export HOME=/home/dev
echo "[entrypoint] HOME normalized: $(id dev 2>/dev/null | head -c 40)"

# 模板首启：vi_plan/vi_apply（计划即唯一事实源；preserve 清单保护用户升级产物；
# source ../docker/docker.sh 相对依赖链在 entrypoint（非 $0 依赖）语境下缺失，
# docker.sh 已在镜像同构布局 /usr/lib/ai-infra/docker/——以绝对路径预 source 补链）
if [ ! -f /home/dev/.vi-applied-pre ]; then
  # POSIX sh 中 `.` 文件不存在=shell 立即退出（不可 || true 恢复）——必须前置检查
  if [ -f /usr/lib/ai-infra/docker/docker.sh ]; then
    . /usr/lib/ai-infra/docker/docker.sh
  fi
  /usr/lib/ai-infra/volume-init/init.sh vi_plan /opt/ai-infra/skel /home/dev /opt/ai-infra/preserve.txt 2>/dev/null || true
  /usr/lib/ai-infra/volume-init/init.sh vi_apply /opt/ai-infra/skel /home/dev /opt/ai-infra/preserve.txt 2>/dev/null || true
  true > /home/dev/.ai-infra-vi-applied 2>/dev/null || true
fi
echo "[entrypoint] pre-dispatch"
# supervisord 日志目录（0377：程序级 setuid 后 logfile 打开 EACCES 防护）
mkdir -p /tmp/devbox-logs && chmod 0777 /tmp/devbox-logs 2>/dev/null || true
# 兜底铺入（vi_apply 依赖链在容器 exec 语境缺失时 cp -rn 等价铺入——实测铺入成功）
cp -rn /opt/ai-infra/skel/. /home/dev/ 2>/dev/null || true
# omz：HOME symlink → 共享本体 /opt/ai-infra/omz（.zshrc ZSH=$HOME/.oh-my-zsh 与
# /opt 直引两态兼容；omz 升级=换镜像统一）；LazyVim starter 并入（cli 层 starter
# 在 /opt/ai-infra/lazyvim-starter，skel/lazyvim 仅 lua/config——补全 init.lua 等）
if [ -d /opt/ai-infra/omz ] && [ ! -e /home/dev/.oh-my-zsh ]; then
  ln -sfn /opt/ai-infra/omz /home/dev/.oh-my-zsh
fi
if [ -d /opt/ai-infra/lazyvim-starter ] && [ -d /home/dev/lazyvim ]; then
  cp -rn /opt/ai-infra/lazyvim-starter/. /home/dev/lazyvim/ 2>/dev/null || true
fi
# omz：HOME symlink → 共享本体 /opt/ai-infra/omz（.zshrc ZSH=$HOME/.oh-my-zsh 与
# /opt 直引两态兼容；omz 升级=换镜像统一）
if [ -d /opt/ai-infra/omz ] && [ ! -e /home/dev/.oh-my-zsh ]; then
  ln -sfn /opt/ai-infra/omz /home/dev/.oh-my-zsh
fi
# LazyVim starter 并入（cli 层 starter 在 /opt；skel/lazyvim 仅 lua/config——补全 init.lua 等）
if [ -d /opt/ai-infra/lazyvim-starter ] && [ -d /home/dev/lazyvim ]; then
  cp -rn /opt/ai-infra/lazyvim-starter/. /home/dev/lazyvim/ 2>/dev/null || true
fi
if [ -x /usr/lib/ai-infra/volume-init/init.sh ] && [ ! -f "$HOME/.ai-infra-vi-applied" ]; then
  /usr/lib/ai-infra/volume-init/init.sh vi_plan /opt/ai-infra/skel "$HOME" /opt/ai-infra/preserve.txt
  /usr/lib/ai-infra/volume-init/init.sh vi_apply /opt/ai-infra/skel "$HOME" /opt/ai-infra/preserve.txt 2>/dev/null || true
  touch "$HOME/.ai-infra-vi-applied" 2>/dev/null || true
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
