#!/bin/sh
# docker/devbox-ssh/entrypoint.sh —— devbox-ssh 容器入口（PUID/PGID/dev_user 参数化归一）
# 继承 docker/devbox-base/entrypoint.sh 归一模式（usermod 改名 + UID 归一 + 模板首启），
# 本副本按三参数展开：
#   DEV_USER（默认 dev）   —— 登录用户名（YAML dev_user → Makefile -e 注入），HOME=/home/$DEV_USER
#   PUID/PGID（默认 1000） —— 归一目标 uid/gid（YAML puid/pgid: auto 由 Makefile 解析为
#                             宿主 id -u/id -g 后注入，消部署侧硬编码）
#   DEVBOX_SSH_PUBKEY      —— make up 生成的部署公钥，注入 $DEV_HOME/.ssh/authorized_keys
# 镜像 ghcr.io/<ORG>/ai-infra/devbox-ssh:stable CI 重建前的部署期补丁（临时方案，交付报告注明）：
#   ① cli 层 COPY /usr 覆盖丢失 /etc/alternatives → /usr/bin/vim 悬空符号链接修复；
#   ② supervisor conf 以 %(ENV_DEV_USER)s/%(ENV_DEV_HOME)s 参数化——本脚本 export 后
#      supervisord 解析时展开（supervisord 4.3.0 实证支持）。
if [ "${ENTRYPOINT_TRACE:-0}" = "1" ]; then
  set -x
fi
set -eu
DEV_USER="${DEV_USER:-dev}"
DEV_HOME="/home/$DEV_USER"
PUID="${PUID:-1000}"
PGID="${PGID:-1000}"
echo "[entrypoint] start PUID=$PUID PGID=$PGID DEV_USER=$DEV_USER CMD=$*"

# ── dev 用户归一（继承 devbox-base 模式；按 UID 幂等诊断）──────────────
# 镜像内烘焙用户（ubuntu, uid 1000）处置：目标 UID 已被占用 → 继承式归一
# （usermod -l 改名 + HOME 移动，保留原属主数据）；目标 UID 空闲 → useradd 新建。
if getent passwd "$PUID" >/dev/null 2>&1; then
  existing=$(getent passwd "$PUID" | cut -d: -f1)
  existing_home=$(getent passwd "$PUID" | cut -d: -f6)
  if [ "$existing" != "$DEV_USER" ]; then
    existing_group=$(id -gn "$existing" 2>/dev/null || echo "$existing")
    groupadd -g "$PGID" "$DEV_USER" 2>/dev/null || true
    usermod -l "$DEV_USER" -d "$DEV_HOME" -m "$existing" 2>/dev/null || \
      usermod -l "$DEV_USER" -d "$DEV_HOME" "$existing" 2>/dev/null || true
    # 组名跟随归一（烘焙组名 ubuntu → $DEV_USER；组名被占用时保持原名，不影响 uid/gid 归一）
    groupmod -n "$DEV_USER" "$existing_group" 2>/dev/null || true
  fi
else
  groupadd -g "$PGID" "$DEV_USER" 2>/dev/null || true
  useradd -m -u "$PUID" -g "$PGID" -s /bin/zsh "$DEV_USER" 2>/dev/null || \
    useradd -m -u "$PUID" -g "$PGID" "$DEV_USER" || \
    { echo "[entrypoint] ERROR: useradd $DEV_USER ($PUID:$PGID) failed"; exit 1; }
fi
groupmod -g "$PGID" "$DEV_USER" 2>/dev/null || true
usermod -u "$PUID" -g "$PGID" "$DEV_USER" 2>/dev/null || true

# uid/gid 变更后目录属主同步（幂等：属主已对齐则 no-op；烘焙 HOME 与新 HOME 双覆盖）
chown -R "$PUID:$PGID" "$DEV_HOME" 2>/dev/null || true
if [ -n "${existing_home:-}" ] && [ -d "$existing_home" ] && [ "$existing_home" != "$DEV_HOME" ]; then
  chown -R "$PUID:$PGID" "$existing_home" 2>/dev/null || true
fi
# VOLUME 匿名卷首挂 root 属主兜底（copy-on-first-run 不改属主）
if [ "$(stat -c %u "$DEV_HOME" 2>/dev/null)" != "$PUID" ]; then
  chmod -R a+rwX "$DEV_HOME" 2>/dev/null || true
fi

# HOME 归一 export（vi_apply 目标/skel 铺入/登录会话/supervisord %(ENV) 同源）
export HOME="$DEV_HOME"
export DEV_USER DEV_HOME
echo "[entrypoint] HOME normalized: $(id "$DEV_USER" 2>/dev/null | head -c 60)"

# 模板首启：vi_plan/vi_apply（计划即唯一事实源；preserve 清单保护用户升级产物；
# docker.sh 镜像同构布局 /usr/lib/ai-infra/docker/——绝对路径预 source 补链）
if [ ! -f "$DEV_HOME/.vi-applied-pre" ]; then
  # POSIX sh 中 `.` 文件不存在=shell 立即退出——必须前置检查
  if [ -f /usr/lib/ai-infra/docker/docker.sh ]; then
    . /usr/lib/ai-infra/docker/docker.sh
  fi
  /usr/lib/ai-infra/volume-init/init.sh vi_plan /opt/ai-infra/skel "$DEV_HOME" /opt/ai-infra/preserve.txt 2>/dev/null || true
  /usr/lib/ai-infra/volume-init/init.sh vi_apply /opt/ai-infra/skel "$DEV_HOME" /opt/ai-infra/preserve.txt 2>/dev/null || true
  true > "$DEV_HOME/.ai-infra-vi-applied" 2>/dev/null || true
fi
echo "[entrypoint] pre-dispatch"
# supervisord 日志目录（0377：程序级 setuid 后 logfile 打开 EACCES 防护）
mkdir -p /tmp/devbox-logs && chmod 0777 /tmp/devbox-logs 2>/dev/null || true
# 兜底铺入（vi_apply 依赖链在容器 exec 语境缺失时 cp -rn 等价铺入）
cp -rn /opt/ai-infra/skel/. "$DEV_HOME/" 2>/dev/null || true
# omz：HOME symlink → 共享本体 /opt/ai-infra/omz（.zshrc ZSH=$HOME/.oh-my-zsh 两态兼容）
if [ -d /opt/ai-infra/omz ] && [ ! -e "$DEV_HOME/.oh-my-zsh" ]; then
  ln -sfn /opt/ai-infra/omz "$DEV_HOME/.oh-my-zsh"
fi
# LazyVim starter 并入（cli 层 starter 在 /opt/ai-infra/lazyvim-starter；skel/lazyvim 仅 lua/config）
if [ -d /opt/ai-infra/lazyvim-starter ] && [ -d "$DEV_HOME/lazyvim" ]; then
  cp -rn /opt/ai-infra/lazyvim-starter/. "$DEV_HOME/lazyvim/" 2>/dev/null || true
fi
if [ -x /usr/lib/ai-infra/volume-init/init.sh ] && [ ! -f "$HOME/.ai-infra-vi-applied" ]; then
  /usr/lib/ai-infra/volume-init/init.sh vi_plan /opt/ai-infra/skel "$HOME" /opt/ai-infra/preserve.txt
  /usr/lib/ai-infra/volume-init/init.sh vi_apply /opt/ai-infra/skel "$HOME" /opt/ai-infra/preserve.txt 2>/dev/null || true
  touch "$HOME/.ai-infra-vi-applied" 2>/dev/null || true
fi
# 铺入产物属主回正（vi_apply/cp 以 root 执行；幂等）
chown -R "$PUID:$PGID" "$DEV_HOME" 2>/dev/null || true

# HOME 权限收敛（sshd StrictModes：HOME 不可 group/other 可写）
chmod 0750 "$DEV_HOME" 2>/dev/null || true
install -d -m 0700 -o "$PUID" -g "$PGID" "$DEV_HOME/.ssh"

# ── SSH 部署公钥注入（make up 生成 → DEVBOX_SSH_PUBKEY 传入；去重追加）──────
if [ -n "${DEVBOX_SSH_PUBKEY:-}" ]; then
  umask_bak=$(umask)
  umask 077
  if ! grep -qxF "$DEVBOX_SSH_PUBKEY" "$DEV_HOME/.ssh/authorized_keys" 2>/dev/null; then
    printf '%s\n' "$DEVBOX_SSH_PUBKEY" >> "$DEV_HOME/.ssh/authorized_keys"
    echo "[entrypoint] authorized_keys injected (deploy pubkey)"
  fi
  chmod 0600 "$DEV_HOME/.ssh/authorized_keys" 2>/dev/null || true
  umask "$umask_bak"
  chown -R "$PUID:$PGID" "$DEV_HOME/.ssh"
fi

# ── 登录密码（YAML user_password → DEVBOX_USER_PASSWORD；缺省 123 由 Makefile 传入）──
# chpasswd 设置 dev_user 密码 + sshd_config.d drop-in 开启 PasswordAuthentication
# → SSH 密码登录可用。部署态明文经 docker -e 注入（docker inspect 可见；公开仓零入库；
# 缺省 123 为需求方拍板——样例注释已提示部署时修改）
if [ -n "${DEVBOX_USER_PASSWORD:-}" ]; then
  echo "$DEV_USER:$DEVBOX_USER_PASSWORD" | chpasswd
  echo "[entrypoint] login password set for $DEV_USER"
fi
mkdir -p /etc/ssh/sshd_config.d
printf 'PasswordAuthentication yes\n' > /etc/ssh/sshd_config.d/99-devbox.conf

# ── vim 符号链接运行期修复（ghcr devbox-ssh:stable 实证悬空——CI 重建后可移除）──
# 根因：cli 层 COPY /usr /usr 携入 /usr/bin/vim → /etc/alternatives/vim 符号链接，
# 但 /etc 不在 COPY 覆盖范围 → alternatives 条目缺失 → /usr/bin/vim 悬空。
for v in vim vimdiff view vimview vi; do
  if [ -L "/usr/bin/$v" ] && [ ! -e "/usr/bin/$v" ] && [ -x /usr/bin/vim.gtk3 ]; then
    ln -sf /usr/bin/vim.gtk3 "/usr/bin/$v" 2>/dev/null || true
  fi
done

# ── 组网件开关已移除（需求方验收反馈③：开关功能不需要）────────────────

# ── /work 工作区归一（D25 数据卷口径；make up 将 work 宿主目录 bind 至 /work）────
# 属主修复：镜像 VOLUME /work 匿名卷/bind 均收敛为 dev(PUID:PGID)——可创建可删除；
# ~/work 符号链接 = SSH 登录便捷入口（登录 shell 直达 /work）
if [ -d /work ]; then
  chown -R "$PUID:$PGID" /work 2>/dev/null || true
  chmod 0750 /work 2>/dev/null || true
  ln -sfn /work "$DEV_HOME/work"
  echo "[entrypoint] 工作区 /work 属主: $(stat -c %U:%G /work 2>/dev/null)（~/work 入口已就绪）"
fi

# ── FileBrowser 多目录（filebrowser_root 列表形态：第 1 项=scope 根，其余以符号
#    链接并入根内——symlink 农场选型，见交付报告选型记录）──────────────────
for spec in ${DEVBOX_FB_EXTRA:-}; do
  fb_name="${spec%%:*}"
  fb_target="${spec#*:}"
  [ -n "$fb_name" ] && [ -n "$fb_target" ] || continue
  ln -sfn "$fb_target" "$DEV_HOME/$fb_name"
done

# ── 容器 IP 与服务提示（运行态解析主接口 IP；登录提示=motd+profile 双通道）────
# IP 形态：hostname -i 首地址（容器主接口运行态解析；devbox-dsh web wrapper 参照
# 为空壳 stub——本形态与其实测语义一致，见交付报告）
mkdir -p /usr/local/share
cat > /usr/local/share/devbox-welcome.sh <<'WEOF'
#!/bin/sh
echo "[devbox] 容器 IP: $(hostname -i 2>/dev/null | awk '{print $1}')  登录用户: ${DEV_USER:-dev}  工作区: /work（~/work）"
echo "[devbox] 服务端口: sshd 22 | ttyd 7681 | filebrowser 8081（宿主映射见部署 ports 配置）"
WEOF
chmod 0755 /usr/local/share/devbox-welcome.sh
# SSH motd（pam_motd noupdate 通道）——每次启动重写，IP 保持新鲜
/usr/local/share/devbox-welcome.sh > /etc/motd 2>/dev/null || true
# bash 会话（ttyd/ssh bash）经 profile.d；zsh 登录会话经 /etc/zsh/zprofile 追加 source（幂等）
ln -sf /usr/local/share/devbox-welcome.sh /etc/profile.d/zz-devbox-welcome.sh
if [ -f /etc/zsh/zprofile ] && ! grep -q devbox-welcome /etc/zsh/zprofile 2>/dev/null; then
  echo '[ -x /usr/local/share/devbox-welcome.sh ] && /usr/local/share/devbox-welcome.sh' >> /etc/zsh/zprofile
fi
echo "[entrypoint] 容器 IP: ${CONTAINER_IP:-$(hostname -i 2>/dev/null | awk '{print $1}')}（服务: sshd 22 / ttyd 7681 / filebrowser 8081；工作区 /work→~/work）"

# 执行分流（继承 devbox-base 选型②：sshd 以 root 起服务——特权端口 22 绑定+
# hostkeys 0600 标准权限；ttyd/filebrowser 由 supervisord conf user=%(ENV_DEV_USER)s 降权）
case "${1:-}" in
  */supervisord|supervisord)
    # supervisord 服务编排（R3）：root 起（conf 内 %(ENV) 降权 ttyd/filebrowser）
    exec "$@"
    ;;
  */sshd|sshd)
    # hostkeys 运行时保险（镜像构建期已生成；卷/清理场景兜底）
    [ -f /etc/ssh/ssh_host_ed25519_key ] || ssh-keygen -A
    exec "$@"
    ;;
  *)
    exec gosu "$DEV_USER" "$@"
    ;;
esac
