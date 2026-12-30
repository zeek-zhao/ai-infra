#!/bin/sh
# docker/mcp-gw/entrypoint.sh —— mcp-gw 容器入口（PUID/PGID 归一 → gosu 降权执行）
# 模式继承：docker/devbox-base/entrypoint.sh 继承式归一（目标 UID 在位→usermod 改名保数据；
# 空闲→useradd 新建）。差异点：降权用数值 uid:gid（消改名失败残留旧身份语义——
# name 形态依赖 usermod 全成功，数值形态 identity 权威）。
# 契约：PUID/PGID env；缺省 1000（与基底 ENV 一致）；auto=宿主探测在部署侧
# （solutions/mcp-gw/Makefile M2 变量区 make 时解析）——entrypoint 只做非数值兜底。
set -eu

PUID="${PUID:-1000}"
PGID="${PGID:-1000}"
# 防御：auto/非数值 → 缺省 1000（基底默认；容器内 id -u 恒为 0 无宿主探测意义）
case "$PUID" in ''|*[!0-9]*) PUID=1000 ;; esac
case "$PGID" in ''|*[!0-9]*) PGID=1000 ;; esac
echo "[entrypoint] start PUID=$PUID PGID=$PGID CMD=$*"

# 显式 root 语义（PUID=0）：跳过归一直跑（防 usermod 改名 root 的灾难路径）
if [ "$PUID" = "0" ]; then
  echo "[entrypoint] PUID=0 root 直跑（显式 root 语义）"
  if [ "$#" -eq 0 ]; then
    mkdir -p /tmp/mcp-gw-logs && chmod 0777 /tmp/mcp-gw-logs 2>/dev/null || true
    echo "[entrypoint] supervisor 四站编排启动（内网口自 18001 起顺序分配——详见渲染 Caddyfile/supervisord conf）"
    exec /usr/bin/supervisord -n -c /etc/supervisor/conf.d/mcp-gw.conf
  fi
  exec "$@"
fi

RUN_USER=mcp

# 继承式归一（devbox-base 同款幂等形态）：UID 在位→改名 mcp 语义；空闲→新建
if getent passwd "$PUID" >/dev/null 2>&1; then
  existing=$(getent passwd "$PUID" | cut -d: -f1)
  if [ "$existing" != "$RUN_USER" ]; then
    groupadd -g "$PGID" "$RUN_USER" 2>/dev/null || true
    usermod -l "$RUN_USER" -d "/home/$RUN_USER" -m "$existing" 2>/dev/null || \
      usermod -l "$RUN_USER" -d "/home/$RUN_USER" "$existing" 2>/dev/null || true
  fi
else
  groupadd -g "$PGID" "$RUN_USER" 2>/dev/null || true
  useradd -m -u "$PUID" -g "$PGID" -s /bin/sh "$RUN_USER" 2>/dev/null || \
    useradd -m -u "$PUID" -g "$PGID" "$RUN_USER"
fi
groupmod -g "$PGID" "$RUN_USER" 2>/dev/null || true
usermod -u "$PUID" -g "$PGID" "$RUN_USER" 2>/dev/null || true

# HOME/数据卷属主同步（幂等：属主已对齐则 no-op；失败兜底开放权限保可用——
# /data 为运行时数据目录，bind 语义见 solutions/mcp-gw/mcp-gw.sample.yaml data_dir 项）
mkdir -p "/home/$RUN_USER" /data
chown -R "$PUID:$PGID" "/home/$RUN_USER" /data 2>/dev/null || \
  chmod -R a+rwX "/home/$RUN_USER" /data 2>/dev/null || true
export HOME="/home/$RUN_USER"
echo "[entrypoint] normalized: $(id "$RUN_USER" 2>/dev/null | head -c 60)"

# gerrit 站接线（需求方 2026-12-27 拍板键名 GERRIT_URL → 1.0.8 官方消费面=JSON
# 配置文件 default_gerrit_base_url/gerrit_hosts（wheel 源码实证）——由 env 生成配置
# 并导出官方键 GERRIT_CONFIG_PATH/GERRIT_BASE_URL；GERRIT_USERNAME/GERRIT_HTTP_PASSWORD
# 该版本无消费字段，env 预留传导（版本升级即用））
if [ -n "${GERRIT_URL:-}" ]; then
  # 1.0.8 http_basic 消费字段实证：username + auth_token（探针 401 前置校验原文）；
  # 值来源双键兼容：GERRIT_AUTH_TOKEN（官方键名扁平形态，2026-12-28 拍板）为主，
  # GERRIT_HTTP_PASSWORD 为旧名兜底
  GERRIT_TOKEN_VAL="${GERRIT_AUTH_TOKEN:-${GERRIT_HTTP_PASSWORD:-}}"
  if [ -n "$GERRIT_TOKEN_VAL" ]; then
    printf '{"default_gerrit_base_url":"%s","gerrit_hosts":[{"external_url":"%s","authentication":{"type":"http_basic","username":"%s","auth_token":"%s"}}]}' \
      "$GERRIT_URL" "$GERRIT_URL" "$GERRIT_USERNAME" "$GERRIT_TOKEN_VAL" > "/home/$RUN_USER/gerrit-config.json"
  chmod 0600 "/home/$RUN_USER/gerrit-config.json" 2>/dev/null || true
  chown "$PUID:$PGID" "/home/$RUN_USER/gerrit-config.json" 2>/dev/null || true
  export GERRIT_CONFIG_PATH="/home/$RUN_USER/gerrit-config.json"
  export GERRIT_BASE_URL="$GERRIT_URL"
  echo "[entrypoint] gerrit config generated: $GERRIT_CONFIG_PATH"
  fi
fi

# gerrit TLS 证书链 TOFU 运行时拉取（round-41 需求方拍板：入库件退役=运行时生成物——
# 从 GERRIT_URL openssl s_client 拉链→CA 注入；LAN 内网=TOFU 首拉风险可接受已知情；
# 证书轮换=重启自动重拉 ✓）
GERRIT_URL=$(grep -h '^GERRIT_URL=' /etc/mcp-gw/render/env/gerrit-*.sh 2>/dev/null | head -1 | sed -E "s/^GERRIT_URL='?([^']*)'?/\1/")
if [ -n "$GERRIT_URL" ]; then
  GH=$(printf '%s' "$GERRIT_URL" | sed -E 's|^https?://||;s|/.*$||')
  CHAIN=$(timeout 15 sh -c "echo | openssl s_client -connect $GH:443 -servername $GH 2>/dev/null" | sed -n '/BEGIN CERT/,/END CERT/p')
  if [ -n "$CHAIN" ]; then
    printf '%s\n' "$CHAIN" > /usr/local/share/ca-certificates/gerrit-chain.crt 2>/dev/null
    update-ca-certificates >/dev/null 2>&1 || true
    echo "[entrypoint] gerrit CA 链 TOFU 拉取注入: $GH（$(printf '%s' "$CHAIN" | grep -c BEGIN) 证书）"
  else
    echo "[entrypoint] ⚠ gerrit 链拉取失败（出站校验降级——GERRIT_URL=$GERRIT_URL）"
  fi
fi

# v3 单端口 HTTPS：部署侧渲染产物在位（Makefile 挂载 /etc/mcp-gw/render 只读）→
# supervisord 按渲染编排（caddy + supergateway 实例×N——配置驱动，零静态 conf）
if [ -f /etc/supervisor/conf.d-mcp/supervisord.conf ]; then
  mkdir -p /tmp/mcp-gw-logs && chmod 0777 /tmp/mcp-gw-logs 2>/dev/null || true
  echo "[entrypoint] 渲染编排启动（/etc/supervisor/conf.d-mcp/supervisord.conf——caddy+supergateway 实例×N）"
  # 后端预热（round-21）：supergateway stdio 子进程=首连时派生——atlassian 等冷启动
# 60s+ 期间经 caddy 访问=502 窗口。启动即后台预连各实例 /sse，后端提前派生消窗口。
(
  sleep 6
  for p in $(seq 18001 18020); do
    curl -s -m 90 "http://127.0.0.1:$p/sse" >/dev/null 2>&1 &
  done
  wait
) >/dev/null 2>&1 &
exec gosu "${PUID}:${PGID}" /usr/bin/supervisord -n -c /etc/supervisor/conf.d-mcp/supervisord.conf
fi

# 执行分流（四站 sse 编排为缺省：supervisord 程序×N——内网口自 18001 起顺序分配
# 8891 atlassian/8892 jenkins；显式传参=自定义单进程 gosu 直跑形态）
if [ "$#" -eq 0 ]; then
  mkdir -p /tmp/mcp-gw-logs && chmod 0777 /tmp/mcp-gw-logs 2>/dev/null || true
  echo "[entrypoint] supervisor 四站编排启动（内网口自 18001 起顺序分配——详见渲染 Caddyfile/supervisord conf）"
  exec gosu "$PUID:$PGID" /usr/bin/supervisord -n -c /etc/supervisor/conf.d/mcp-gw.conf
fi
exec gosu "$PUID:$PGID" "$@"
