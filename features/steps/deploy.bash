# features/steps/deploy.bash —— 部署套件步骤（依赖 steps/core.bash 已加载）
#
# 被测入口：solutions/gateway/deploy-suite/cli.sh（python 编排 + shell 入口）。
# 环境要求：docker.sock（真实拉起 devbox 容器于宿主 daemon）、ghcr 登录
# （devbox 镜像 FROM 私有 base）。teardown 按容器名过滤清理（红线合规）。

DP_CONTAINER="devbox-ssh-e2e"
DP_LISTEN_PID=""

dp_setup() {
  core_setup
  local fx="$CORE_STATE_DIR/fixtures"
  mkdir -p "$fx"
  printf '%s\n' \
    'SOLUTION=devbox-ssh' \
    'CONTAINER_NAME=devbox-ssh-e2e' \
    'IMAGE_REF=ai-infra/devbox-ssh:e2e' \
    'PORT=2222' \
    'PUBLISHED=false' \
    'NETWORK=ai-infra-net' \
    'LABELS=ai-infra.service.port=2222;ai-infra.service.path=/ssh;ai-infra.service.name=devbox-ssh;homepage.group=服务;homepage.name=devbox-ssh;homepage.icon=mdi-console;homepage.href=/ssh/;homepage.description=SSH 8888 / ttyd 7681' \
    'HOMEPAGE_GROUP=服务' \
    'HOMEPAGE_NAME=devbox-ssh' \
    'HOMEPAGE_ICON=mdi-console' \
    'HOMEPAGE_HREF=/ssh/' \
    'HOMEPAGE_DESCRIPTION=SSH 8888 / ttyd 7681' \
    'PROBE=bash -c "for i in 1 2 3 4 5 6 7 8 9 10; do (exec 3<>/dev/tcp/127.0.0.1/22) 2>/dev/null && exit 0; sleep 1; done; exit 1"' \
    > "$fx/devbox-ssh.env"
  cat > "$fx/devbox-ssh-fail.env" <<'EOF'
SOLUTION=devbox-ssh
CONTAINER_NAME=devbox-ssh-e2e
IMAGE_REF=ai-infra/devbox-ssh:e2e
PORT=2222
PUBLISHED=false
NETWORK=ai-infra-net
PROBE=false
EOF
  DP_LISTEN_PID=""
}

dp_teardown() {
  echo "$CORE_STATE_DIR" > /tmp/last-state.txt
  if [ -n "${DP_LISTEN_PID:-}" ]; then kill "$DP_LISTEN_PID" 2>/dev/null || true; fi
  docker rm -f "$DP_CONTAINER" >/dev/null 2>&1 || true
  core_teardown
}

d_call() { # <fn> [args...]
  local f=$1; shift
  local -a pre=(env CORE_STATE_DIR="$CORE_STATE_DIR" LANG=C.UTF-8)
  run --separate-stderr "${pre[@]}" $FAULT_ENV /bin/sh "$CORE_ROOT/solutions/gateway/deploy-suite/cli.sh" "$f" "$@"
  core_record "$f"
}

# ── Given ────────────────────────────────────────────────────────
step_given_已登录_ghcr() {
  if [ ! -r /secrets/token ]; then
    fail "凭据文件不可读（需挂载 /home/jenkins/.zeek/.secrets:/secrets:ro）"
  fi
  local tok
  tok=$(grep '^GH_TOKEN:' /secrets/token | awk '{print $2}' | tr -d '"')
  [ -n "$tok" ] || fail "凭据文件缺 GH_TOKEN"
  printf '%s' "$tok" | docker login ghcr.io -u zeek-zhao --password-stdin >/dev/null 2>&1 \
    || fail "ghcr 登录失败"
}

step_given_devbox_镜像已构建() {
  docker build -q -t ai-infra/devbox-ssh:e2e "$CORE_ROOT/solutions/devbox-ssh" >/dev/null \
    || fail "devbox 镜像构建失败"
}

step_given_部署答案文件已就绪() {
  # 部署答案文件已就绪 [探针为 永假]
  local src="$CORE_STATE_DIR/fixtures/devbox-ssh.env"
  [ "${2:-}" = 永假 ] && src="$CORE_STATE_DIR/fixtures/devbox-ssh-fail.env"
  cp "$src" "$CORE_STATE_DIR/fixtures/answers.env"
}

step_given_端口已被占用() {
  # 端口已被占用 端口为 N（python3 监听 127.0.0.1:N）
  local port="$2"
  python3 -c "import socket,time
s = socket.socket()
s.bind(('127.0.0.1', $port))
s.listen(5)
time.sleep(600)" &
  DP_LISTEN_PID=$!
  local i=0
  while [ "$i" -lt 50 ]; do
    python3 -c "import socket
s = socket.socket()
try:
    s.connect(('127.0.0.1', $port))
    exit(0)
except OSError:
    exit(1)" && break
    sleep 0.2
    i=$((i + 1))
  done
  [ "$i" -lt 50 ] || fail "端口 $port 监听未就绪"
}

# ── When ─────────────────────────────────────────────────────────
step_when_执行部署() {
  # 部署根为 <相对名> [配置为 F] [跳过预检]（相对名拼接 CORE_STATE_DIR）
  local root="$CORE_STATE_DIR/deploy-root" config="" skip=0
  while [ $# -gt 0 ]; do
    case $1 in
      部署根为) root="$CORE_STATE_DIR/$2"; shift 2 ;;
      配置为)   config=$2; shift 2 ;;
      跳过预检) skip=1; shift ;;
      *)        shift ;;
    esac
  done
  mkdir -p "$root"
  echo "DBG: root=$root config=$config answers_exists=$([ -f "$CORE_STATE_DIR/fixtures/answers.env" ] && echo yes || echo no)" >&2
  local -a args=(deploy_suite_run --deploy-root "$root")
  if [ -n "$config" ]; then args+=(--config "$CORE_STATE_DIR/fixtures/$config"); fi
  [ "$skip" = 1 ] && args+=(--skip-preflight)
  d_call "${args[@]}"
}

step_when_再次执行部署() {
  step_when_执行部署 "$@"
}

# ── Then ─────────────────────────────────────────────────────────
step_then_容器在跑() {
  # 容器在跑 容器名 <name>
  local st
  st=$(docker inspect -f '{{.State.Running}}' "$2" 2>/dev/null) \
    || fail "容器不存在: $2"
  [ "$st" = true ] || fail "容器未在运行: $2（$st）"
}

step_then_容器不存在() {
  if docker inspect "$2" >/dev/null 2>&1; then
    fail "容器应已移除: $2"
  fi
}

step_then_探针响应() {
  # 探针响应 端口为 N（容器内 TCP 探测）
  docker exec "$DP_CONTAINER" bash -c 'exec 3<>/dev/tcp/127.0.0.1/2222' >/dev/null 2>&1 \
    || fail "容器内 2222 探测失败"
}

step_then_报告三份落部署根() {
  local d="$CORE_STATE_DIR/deploy-root" f
  for f in report.yaml report.json report.md; do
    [ -s "$d/$f" ] || fail "报告缺失或为空: $d/$f"
  done
}

step_then_回滚快照存在() {
  local n
  n=$(find "$CORE_STATE_DIR/deploy-root/backups" -mindepth 3 -maxdepth 3 -type d 2>/dev/null | grep -c . || true)
  [ "$n" -ge 1 ] || fail "回滚快照应存在（deploy-root/backups/<方案>/<主机>/<时间戳>）"
}

step_then_拉起参数含异端口映射() {
  # deploy.py emit 拉起参数行走事件流 stderr（--separate-stderr→$stderr）
  printf '%s' "${stderr:-}" | grep -qE '\-p 127\.0\.0\.1:8888:[0-9]+( |$)' \
    || printf '%s' "$LAST_STDOUT" | grep -qE '\-p 127\.0\.0\.1:8888:[0-9]+( |$)' \
    || fail "拉起参数应含异端口映射 -p 127.0.0.1:8888:<容器端口>（host_port 真源驱动）"
}

# ── 批 2：G+D 组合部署（验收矩阵）──
step_when_组合部署_gateway_与_devbox() {
  export CORE_STATE_DIR="$CORE_STATE_DIR"
  # G：gateway 部署——8000 已被现役 gateway 容器占用（真实验收语境）→ 复用断言现役；
  #    空闲 → 本地新起（--load 验证镜像）
  if docker ps --format '{{.Ports}}' | grep -q '127.0.0.1:8000->8000/tcp'; then
    G_OK=1
    G_REUSE=1
  else
    G_REUSE=0
    docker rm -f gd-gateway >/dev/null 2>&1 || true
    if docker run -d --name gd-gateway -p 127.0.0.1:8000:8000 -p 127.0.0.1:9999:8000 \
      ai-infra/gateway:stable >/dev/null 2>&1; then
      G_OK=1
    else
      G_OK=0
    fi
  fi
  # D：devbox 非交互部署（8888→22）
  if /bin/sh "$CORE_ROOT/solutions/gateway/deploy-suite/cli.sh" deploy_suite_run \
    --deploy-root "$CORE_STATE_DIR/gd-deploy-root" \
    --config "$CORE_STATE_DIR/fixtures/devbox-ssh.env" --skip-preflight >/dev/null 2>&1; then
    D_OK=1
  else
    D_OK=0
  fi
  LAST_STATUS=$((G_OK == 1 && D_OK == 1 ? 0 : 1))
  export LAST_STATUS
  export G_REUSE
  if [ "$LAST_STATUS" != 0 ]; then
    echo "G+D FAIL: G_OK=$G_OK D_OK=$D_OK" >&2
    docker logs gd-gateway 2>&1 | tail -2 >&2 || true
  fi
}

step_then_组合断言_gateway_双端口_devbox_单端口并存() {
  # gateway 双端口（8000/9999）+ devbox 单端口（8888→22）并存断言
  local gw_name="gd-gateway"
  [ "${G_REUSE:-0}" = 1 ] && gw_name="gateway"
  docker port "$gw_name" 2>/dev/null | grep -q '8000' || fail "gateway 8000 映射缺失"
  docker port "$gw_name" 2>/dev/null | grep -q '9999' || fail "gateway 9999 映射缺失"
  docker port devbox-ssh-e2e 2>/dev/null | grep -q '8888' || fail "devbox 8888 映射缺失"
  docker inspect -f '{{.State.Running}}' "$gw_name" | grep -q true || fail "gateway 容器未运行"
  docker inspect -f '{{.State.Running}}' devbox-ssh-e2e | grep -q true || fail "devbox 容器未运行"
  [ "${G_REUSE:-0}" = 0 ] && docker rm -f gd-gateway >/dev/null 2>&1 || true
  docker rm -f devbox-ssh-e2e >/dev/null 2>&1
  printf 'G+D=ok\n'
}
