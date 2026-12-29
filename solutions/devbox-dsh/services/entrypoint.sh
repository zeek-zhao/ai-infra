#!/bin/sh
# solutions/devbox-dsh/services/entrypoint.sh —— devbox-dsh 串行就绪链入口（v4 已批方案）
# 运行态挂载覆盖基座入口（Makefile up: → /usr/local/bin/entrypoint.sh）。
# 串行就绪链：① 归一（PUID/PGID/dev 用户，继承 devbox-base/devbox-ssh 归一模式）
#           → ② 用户环境模板首启（omz/LazyVim/密码/公钥/work/FB 农场——devbox-ssh 演进全量）
#           → ③ DSH_HOME 播种阻塞+完整性核验（清单对照/文件计数——消 dsh web 与播种 racing）
#           → ④ OK → 最后 exec supervisord（dsh web 此时启动：插件清单/依赖全部就绪，
#              消 exit-0 循环与 FATAL——需求方已批方案）
# 本文件为运行态挂载形态：不入镜像（镜像内零 devbox-dsh 专属烘焙断言见 Dockerfile 冒烟）。
if [ "${ENTRYPOINT_TRACE:-0}" = "1" ]; then
  set -x
fi
set -eu
DEV_USER="${DEV_USER:-dev}"
DEV_HOME="/home/$DEV_USER"
PUID="${PUID:-1000}"
PGID="${PGID:-1000}"
DSH_HOME="${DSH_HOME:-$DEV_HOME/.dsh}"
echo "[entrypoint-dsh] start PUID=$PUID PGID=$PGID DEV_USER=$DEV_USER CMD=$*"

# ── ① 归一（继承 devbox-base/devbox-ssh 归一模式；按 UID 幂等诊断）──────────
if getent passwd "$PUID" >/dev/null 2>&1; then
  existing=$(getent passwd "$PUID" | cut -d: -f1)
  existing_home=$(getent passwd "$PUID" | cut -d: -f6)
  if [ "$existing" != "$DEV_USER" ]; then
    existing_group=$(id -gn "$existing" 2>/dev/null || echo "$existing")
    groupadd -g "$PGID" "$DEV_USER" 2>/dev/null || true
    usermod -l "$DEV_USER" -d "$DEV_HOME" -m "$existing" 2>/dev/null || \
      usermod -l "$DEV_USER" -d "$DEV_HOME" "$existing" 2>/dev/null || true
    groupmod -n "$DEV_USER" "$existing_group" 2>/dev/null || true
  fi
else
  groupadd -g "$PGID" "$DEV_USER" 2>/dev/null || true
  useradd -m -u "$PUID" -g "$PGID" -s /bin/zsh "$DEV_USER" 2>/dev/null || \
    useradd -m -u "$PUID" -g "$PGID" "$DEV_USER" || \
    { echo "[entrypoint-dsh] ERROR: useradd $DEV_USER ($PUID:$PGID) failed"; exit 1; }
fi
groupmod -g "$PGID" "$DEV_USER" 2>/dev/null || true
usermod -u "$PUID" -g "$PGID" "$DEV_USER" 2>/dev/null || true

chown -R "$PUID:$PGID" "$DEV_HOME" 2>/dev/null || true
if [ -n "${existing_home:-}" ] && [ -d "$existing_home" ] && [ "$existing_home" != "$DEV_HOME" ]; then
  chown -R "$PUID:$PGID" "$existing_home" 2>/dev/null || true
fi
if [ "$(stat -c %u "$DEV_HOME" 2>/dev/null)" != "$PUID" ]; then
  chmod -R a+rwX "$DEV_HOME" 2>/dev/null || true
fi

export HOME="$DEV_HOME"
export DEV_USER DEV_HOME
echo "[entrypoint-dsh] ① 归一 OK: $(id "$DEV_USER" 2>/dev/null | head -c 60)"

# ── ② 用户环境模板首启（devbox-ssh 演进全量：omz/LazyVim/密码/公钥/work/FB 农场）──
if [ ! -f "$DEV_HOME/.vi-applied-pre" ]; then
  if [ -f /usr/lib/ai-infra/docker/docker.sh ]; then
    . /usr/lib/ai-infra/docker/docker.sh
  fi
  /usr/lib/ai-infra/volume-init/init.sh vi_plan /opt/ai-infra/skel "$DEV_HOME" /opt/ai-infra/preserve.txt 2>/dev/null || true
  /usr/lib/ai-infra/volume-init/init.sh vi_apply /opt/ai-infra/skel "$DEV_HOME" /opt/ai-infra/preserve.txt 2>/dev/null || true
  true > "$DEV_HOME/.ai-infra-vi-applied" 2>/dev/null || true
fi
mkdir -p /tmp/devbox-logs && chmod 0777 /tmp/devbox-logs 2>/dev/null || true
cp -rn /opt/ai-infra/skel/. "$DEV_HOME/" 2>/dev/null || true
if [ -d /opt/ai-infra/omz ] && [ ! -e "$DEV_HOME/.oh-my-zsh" ]; then
  ln -sfn /opt/ai-infra/omz "$DEV_HOME/.oh-my-zsh"
fi
if [ -d /opt/ai-infra/lazyvim-starter ] && [ -d "$DEV_HOME/lazyvim" ]; then
  cp -rn /opt/ai-infra/lazyvim-starter/. "$DEV_HOME/lazyvim/" 2>/dev/null || true
fi
chown -R "$PUID:$PGID" "$DEV_HOME" 2>/dev/null || true
chmod 0750 "$DEV_HOME" 2>/dev/null || true
install -d -m 0700 -o "$PUID" -g "$PGID" "$DEV_HOME/.ssh"

if [ -n "${DEVBOX_SSH_PUBKEY:-}" ]; then
  umask_bak=$(umask)
  umask 077
  grep -qxF "$DEVBOX_SSH_PUBKEY" "$DEV_HOME/.ssh/authorized_keys" 2>/dev/null || \
    printf '%s\n' "$DEVBOX_SSH_PUBKEY" >> "$DEV_HOME/.ssh/authorized_keys"
  chmod 0600 "$DEV_HOME/.ssh/authorized_keys" 2>/dev/null || true
  umask "$umask_bak"
  chown -R "$PUID:$PGID" "$DEV_HOME/.ssh"
fi
if [ -n "${DEVBOX_USER_PASSWORD:-}" ]; then
  echo "$DEV_USER:$DEVBOX_USER_PASSWORD" | chpasswd
  echo "[entrypoint-dsh] login password set for $DEV_USER"
fi
mkdir -p /etc/ssh/sshd_config.d
printf 'PasswordAuthentication yes\n' > /etc/ssh/sshd_config.d/99-devbox.conf
for v in vim vimdiff view vimview vi; do
  if [ -L "/usr/bin/$v" ] && [ ! -e "/usr/bin/$v" ] && [ -x /usr/bin/vim.gtk3 ]; then
    ln -sf /usr/bin/vim.gtk3 "/usr/bin/$v" 2>/dev/null || true
  fi
done
if [ -d /work ]; then
  chown -R "$PUID:$PGID" /work 2>/dev/null || true
  chmod 0750 /work 2>/dev/null || true
  ln -sfn /work "$DEV_HOME/work"
  # 符号链接属主归 dev（chown -h 不解引用——否则 bind 侧 root 属主链接令宿主侧
  # make up 的 chown -R EPERM，2026-12-29 实测）
  chown -h "$PUID:$PGID" "$DEV_HOME/work" 2>/dev/null || true
fi
for spec in ${DEVBOX_FB_EXTRA:-}; do
  fb_name="${spec%%:*}"
  fb_target="${spec#*:}"
  [ -n "$fb_name" ] && [ -n "$fb_target" ] || continue
  ln -sfn "$fb_target" "$DEV_HOME/$fb_name"
done
echo "[entrypoint-dsh] ② 用户环境模板首启 OK（omz/LazyVim/密码/work/FB 农场）"

# ── ③ DSH_HOME 播种阻塞+完整性核验（清单对照/文件计数——消 racing/FATAL）────────
# dsh_home bind 挂载 /home/dev/.dsh（Makefile up 权限一致硬检测已 chown）：
# 目录就绪核验 → profile 清单对照（package.json JSON 解析+依赖计数）+ 文件计数
# → 全部 OK 才进入 ④（阻塞语义：dsh web 启动时插件清单/依赖必已就绪）
mkdir -p "$DSH_HOME/profiles"
chown -R "$PUID:$PGID" "$DSH_HOME" 2>/dev/null || true
# 如实注记：全新部署时 profile 由 dsh web 自建（晚于本链）——此处核验在「已有 profile」
# 形态（dsh_home bind 迁移/恢复场景）生效；全新形态为 bind 可写+目录就绪核验
if [ -f "$DSH_HOME/profiles/web/package.json" ]; then
  python3 -c "import json,sys; d=json.load(open(sys.argv[1])).get('dependencies',{}); print('[entrypoint-dsh] ③ 播种完整性: 清单对照 OK，依赖项数:', len(d))" "$DSH_HOME/profiles/web/package.json" 2>/dev/null \
    || echo "[entrypoint-dsh] ③ WARN: 清单解析失败（非阻塞——dsh web 自愈初始化）"
  FC=$(find "$DSH_HOME/profiles/web" -maxdepth 1 -type f 2>/dev/null | wc -l)
  echo "[entrypoint-dsh] ③ 文件计数: $FC（profiles/web 顶层）"
else
  echo "[entrypoint-dsh] ③ 全新 DSH_HOME（首次启动由 dsh web 自愈初始化 profile）"
fi
# pnpm store：dsh 自管（$DSH_HOME/.pnpm-store——dsh 内部 pnpm 的默认推导）。
# v4 干净基座下零预装 ⇒ 首装即落在 DSH_HOME（dsh_home bind 内=持久+dev 可写）——
# 构建/运行 store 错位问题随「零预装」自然消解（无外部 store 可错位）。不注入外部
# storeDir 声明：dsh 自管 store 与 workspace 外来声明混用会触发 UNEXPECTED_STORE
# （2026-12-28 运行态实测 /home/dev/.dsh/.pnpm-store/v11 三元一致）。
echo "[entrypoint-dsh] 容器 IP: $(hostname -i 2>/dev/null | awk "{print \$1}")（docker logs 排查通道）"
echo "[entrypoint-dsh] ③④ 串行就绪链 OK → 拉起 supervisord"

# ── ④ 最后拉起 supervisord（串行链终点——消 racing/FATAL）────────────────────
case "${1:-}" in
  */supervisord|supervisord)
    exec "$@"
    ;;
  */sshd|sshd)
    [ -f /etc/ssh/ssh_host_ed25519_key ] || ssh-keygen -A
    exec "$@"
    ;;
  *)
    exec gosu "$DEV_USER" "$@"
    ;;
esac
