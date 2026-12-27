#!/bin/sh
# docker/devbox-dsh/devbox-dsh-web.sh —— DSH Web 服务启动包装（supervisord [program:dsh] 调用）
# 职责：运行时解析容器主接口 IPv4/IPv6 字面量后启动 dsh web。dsh web --help 明示
# --host 只收「本地某接口的具体 IPv4/IPv6 字面量，wildcard 拒收」——容器 IP 随部署变化，
# 必须运行态解析后传入（2026-12-27 devbox-ssh:stable 容器内实测：固定容器 IP 启动正常）。
# 环境变量（Makefile/YAML 为唯一配置源；此处仅缺省兜底）：
#   DSH_PROFILE   启动 profile（默认 web；web 首启自动从发行模板初始化，实测）
#   DSH_WEB_PORT  监听端口（默认 8080 = config/ports.yaml dsh-web 真源）
#   DSH_HOME      DSH 数据目录（默认 $HOME/.dsh；profiles/插件随 HOME 卷持久）
# 日志：stdout→supervisord→/tmp/devbox-logs/devbox-dsh.log（首启含 dsh web 监听行）。
set -eu
DSH_PROFILE="${DSH_PROFILE:-web}"
DSH_WEB_PORT="${DSH_WEB_PORT:-8080}"
DSH_HOME="${DSH_HOME:-$HOME/.dsh}"
export DSH_HOME

# 构建期烘焙插件 profile 首启播种（清单随镜像交付；HOME 卷持久化后以卷内为准）
if [ -d /opt/dsh-appdata/profiles/web ] && [ ! -d "$DSH_HOME/profiles/web" ]; then
  mkdir -p "$DSH_HOME/profiles"
  cp -r /opt/dsh-appdata/profiles/web "$DSH_HOME/profiles/"
  echo "[devbox-dsh-web] 插件 profile 播种: /opt/dsh-appdata → $DSH_HOME（首启一次）"
fi

# 主接口 IP：hostname -i 多址时过滤 loopback 取首个；兜底 ip addr（devbox-ssh 基底实装 iproute2）
IP="$(hostname -i 2>/dev/null | tr '[:space:]' '\n' | grep -v '^127\.' | grep -v '^$' | head -1)"
if [ -z "$IP" ] && command -v ip >/dev/null 2>&1; then
  IP="$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -1)"
fi
if [ -z "$IP" ]; then
  echo "[devbox-dsh-web] ERROR: 容器接口 IP 解析失败（hostname -i / ip addr 均空）" >&2
  exit 1
fi
echo "[devbox-dsh-web] dsh --profile $DSH_PROFILE --host $IP --port $DSH_WEB_PORT（DSH_HOME=$DSH_HOME）"
exec dsh --profile "$DSH_PROFILE" --host "$IP" --port "$DSH_WEB_PORT" --no-open
