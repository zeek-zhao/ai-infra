#!/bin/bash
# delivery-build-chain.sh —— 7 交付镜像真实构建（docker driver 本地链；CI-only 不推送）
set -u
cd /work
LOG=/tmp/delivery-chain.log
: > "$LOG"

build() { # <名> [额外 build-args]
  local l=$1
  echo "── build $l ──" | tee -a "$LOG"
  DOCKER_BUILDKIT=1 docker build -f "docker/Dockerfile.$l" -t "ai-infra/$l:stable" /work >> "$LOG" 2>&1
  local rc=$?
  echo "build $l exit=$rc" | tee -a "$LOG"
  [ $rc -ne 0 ] && exit $rc
}

smoke() { # <名> <冒烟命令>
  local l=$1 cmd=$2
  echo "── smoke $l ──" | tee -a "$LOG"
  out=$(docker run --rm --entrypoint /bin/sh "ai-infra/$l:stable" -c "$cmd" 2>&1 | head -3)
  echo "smoke $l: $out" | tee -a "$LOG"
}

build devbox-ssh
smoke devbox-ssh "sshd -t && echo sshd-ok && node --version && python3 --version && go version && ttyd --version >/dev/null && filebrowser version >/dev/null && echo devbox-ssh-smoke-ok"

build devbox-ssh-plus
smoke devbox-ssh-plus "gdb --version | head -1 && valgrind --version && echo plus-smoke-ok"

build devbox-dsh
smoke devbox-dsh "test -d /opt/dsh/node_modules && CHROMIUM=$(find /opt/ai-infra/ms-playwright -name headless_shell -o -name chrome 2>/dev/null | head -1) && \"\$CHROMIUM\" --headless --no-sandbox --disable-gpu --dump-dom about:blank >/dev/null 2>&1 && echo dsh-smoke-ok"

build gateway
smoke gateway "caddy version && xray run -version 2>&1 | head -1 && sing-box version | head -1 && cloudflared --version && tailscale --version | head -1 && test -f /opt/homepage/.next/BUILD_ID && echo gateway-smoke-ok"

build mcp-gw
smoke mcp-gw "supergateway --help 2>&1 | head -1 && test -f /etc/mcp-gw/servers.yaml && github-mcp-server --version && echo mcp-gw-smoke-ok"

build magpie-gw
smoke magpie-gw "python3 -c \"import importlib.metadata as m; print('magpie', m.version('magpie'))\" && echo magpie-gw-smoke-ok"

build deploy-kit
smoke deploy-kit "docker --version && docker compose version && test -x /usr/local/bin/DEPLOY && echo deploykit-smoke-ok"

echo "DELIVERY CHAIN DONE" | tee -a "$LOG"
