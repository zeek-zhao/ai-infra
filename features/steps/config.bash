# features/steps/config.bash —— config 端口真源步骤（依赖 steps/core.bash 已加载）
#
# 被测入口：python3 common/config/ports.py（python 权威单实现，Q10）。
# 夹具：缺陷复现/合法变体 YAML 在 setup 时写入 $CORE_STATE_DIR/fixtures/。

config_call() {
  local f=$1; shift
  local -a pre=(env CORE_STATE_DIR="$CORE_STATE_DIR" LANG=C.UTF-8)
  local payload_set=0
  case ${STDIN_PAYLOAD+set} in set) payload_set=1 ;; esac
  local payload=${STDIN_PAYLOAD-}
  STDIN_PAYLOAD=""
  local payload_file=""
  local redir=""
  if [ "$payload_set" = 1 ]; then
    payload_file="$CORE_STATE_DIR/stdin.payload"
    printf '%s' "$payload" > "$payload_file"
    redir="$payload_file"
  fi
  if [ -n "$payload_file" ]; then
    run --separate-stderr "${pre[@]}" $FAULT_ENV python3 "$CORE_ROOT/common/config/ports.py" "$f" "$@" < "$redir"
  else
    run --separate-stderr "${pre[@]}" $FAULT_ENV python3 "$CORE_ROOT/common/config/ports.py" "$f" "$@"
  fi
  if [ -n "$payload_file" ]; then rm -f "$payload_file"; fi
  core_record "$f"
}

config_fixtures_init() {
  local fx="$CORE_STATE_DIR/fixtures"
  mkdir -p "$fx"
  cat > "$fx/no-sv.yaml" <<'EOF'
ports:
  - solution: a
    service: web
    port: 8080
    protocol: tcp
    published: true
    loopback: false
EOF
  cat > "$fx/no-published.yaml" <<'EOF'
schema_version: 2
ports:
  - solution: a
    service: web
    port: 8080
    protocol: tcp
    loopback: false
EOF
  cat > "$fx/bad-type.yaml" <<'EOF'
schema_version: 2
ports:
  - solution: a
    service: web
    port: "8080"
    protocol: tcp
    published: true
    loopback: false
EOF
  cat > "$fx/dup-8082.yaml" <<'EOF'
schema_version: 2
ports:
  - solution: devbox-ssh-plus
    service: filebrowser-system
    port: 8082
    host_port: 8082
    protocol: tcp
    published: true
    loopback: false
  - solution: gateway
    service: caddy-ask
    port: 8082
    host_port: 8082
    protocol: tcp
    published: true
    loopback: false
EOF
  cat > "$fx/loopback-pub.yaml" <<'EOF'
schema_version: 2
ports:
  - solution: magpie-gw
    service: panel
    port: 3430
    host_port: 3430
    protocol: tcp
    published: true
    loopback: true
EOF
  cat > "$fx/partial-published.yaml" <<'EOF'
schema_version: 2
ports:
  - solution: devbox-ssh
    service: sshd
    port: 2222
    host_port: null
    protocol: tcp
    published: false
    loopback: false
  - solution: gateway
    service: homepage
    port: 3000
    host_port: 3000
    protocol: tcp
    published: true
    loopback: false
  - solution: mcp-gw
    service: mcp
    port: 8888
    host_port: 8888
    protocol: tcp
    published: true
    loopback: false
EOF
}

config_setup() {
  core_setup
  config_fixtures_init
}

config_teardown() {
  core_teardown
}

# ── When ─────────────────────────────────────────────────────────
step_when_加载端口真源() {
  config_call cfg_ports_load "$CORE_ROOT/config/ports.yaml"
}

step_when_加载端口文件() {
  config_call cfg_ports_load "$CORE_STATE_DIR/fixtures/$2"
}

step_when_冲突矩阵真源() {
  config_call cfg_ports_conflicts "$CORE_ROOT/config/ports.yaml"
}

step_when_冲突矩阵文件() {
  config_call cfg_ports_conflicts "$CORE_STATE_DIR/fixtures/$2"
}

# ── Then ─────────────────────────────────────────────────────────
step_then_输出键_entries_值为()         { core_assert_kv entries "$1"; }
step_then_输出键_published_值为()       { core_assert_kv published "$1"; }
step_then_输出键_conflicts_值为()       { core_assert_kv conflicts "$1"; }
step_then_输出键_schema_version_值为()  { core_assert_kv schema_version "$1"; }

step_then_矩阵含冲突() {
  # 矩阵含冲突 类型为 <type> 端口为 <port>
  local type="$2" port="$4"
  printf '%s' "$LAST_STDOUT" | grep -Eq "^conflict=$type port=$port( |\$)" \
    || fail "矩阵应含 conflict=$type port=$port（stdout: $LAST_STDOUT）"
}
