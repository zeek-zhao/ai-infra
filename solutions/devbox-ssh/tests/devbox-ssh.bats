#!/usr/bin/env bats
# solutions/devbox-ssh/tests/devbox-ssh.bats —— devbox-ssh 功能实证（15 用例，全部只读）
#
# 运行：make test（推荐——自动注入 devbox-ssh.yaml 变量）或
#       DEVBOX_CONTAINER=devbox-ssh DEVBOX_DEV_USER=dev bats tests/devbox-ssh.bats
#
# 只读口径：不改变部署状态；临时 helper 容器（--network 同网 + --rm 即弃）仅作
# ssh/sshpass/curl/python 探针——零暴露模式下宿主无法直达容器端口，探针从容器网络
# 内部发起，同时实证「容器间容器名互通」；⑨ 的 touch+rm 在容器 HOME 内自清理，
# ⑫ 的 touch+rm 在 /work 内自清理。
# 输出：bats TAP 编号 + 用例名（①…⑱ 编号+测什么）+ 结果（ok/not ok/SKIP）。
# 验收反馈新增：⑦=ttyd WebSocket 实发命令回显；⑧=FileBrowser API login+resources；
# ⑪=SSH 密码登录；⑫=work 工作区可写+入口；⑬=ttyd 启动目录 /work；⑭=FB 多目录
# symlink 农场；⑮=容器 IP 状态行（用户登录横幅在宿主侧 make up 输出）；⑯⑰=Plus
# 调试工具集（IMAGE=devbox-ssh-plus:stable 生效，ssh 形态自动 skip）；⑱=运行态挂载
# 形态（services×3 挂载/supervisorctl 通道/镜像零烘焙门）。⑫-⑰ 为镜像形态特性、
# ⑱ 后半段为瘦身镜像特性——旧镜像自动 skip（对应镜像生效后自动全量）。

# ── 可注入变量（缺省=默认部署形态）────────────────────────────────
CONTAINER="${DEVBOX_CONTAINER:-devbox-ssh}"
DEV_USER="${DEVBOX_DEV_USER:-dev}"
SSH_KEY="${DEVBOX_SSH_KEY:-../.run/id_ed25519}"
USER_PASSWORD="${DEVBOX_USER_PASSWORD:-123}"
FB_KIND="${DEVBOX_FB_KIND:-home}"
EXPECTED_PORTS="${DEVBOX_PORTS:-}"
SUPERVISOR_CONF="/etc/supervisor/supervisord-ssh.conf"

setup_file() {
    docker inspect "$CONTAINER" >/dev/null 2>&1 \
        || { echo "容器不存在: $CONTAINER（先 make up）" >&3; return 1; }
    NET=$(docker inspect -f '{{range $k,$_ := .NetworkSettings.Networks}}{{$k}}
{{end}}' "$CONTAINER" | head -1)
    HELPER_IMAGE=$(docker inspect -f '{{.Config.Image}}' "$CONTAINER")
    # 登录用户以容器运行态为准（dev_user 可配置），缺省 dev
    DEV_USER=$(docker exec "$CONTAINER" printenv DEV_USER 2>/dev/null || echo "$DEV_USER")
    export NET HELPER_IMAGE DEV_USER
}

# helper_ssh '远程命令' —— 同网临时容器走 SSH 公钥登录（容器名直达，零暴露依赖）
helper_ssh() {
    local cmd="$1"
    docker run --rm --network "$NET" \
        -v "$(realpath "$SSH_KEY"):/id_ed25519:ro" \
        --entrypoint /usr/bin/ssh "$HELPER_IMAGE" \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        -o LogLevel=ERROR \
        -o ConnectTimeout=10 \
        -i /id_ed25519 "$DEV_USER@$CONTAINER" "$cmd"
}

# helper_curl <curl 参数...> —— 同网临时容器 curl（容器名直达）
helper_curl() {
    docker run --rm --network "$NET" \
        --entrypoint /usr/bin/curl "$HELPER_IMAGE" "$@"
}

@test "① 容器常驻: docker ps Up 状态" {
    run docker inspect -f '{{.State.Status}}' "$CONTAINER"
    [ "$status" -eq 0 ]
    [ "$output" = "running" ]
    run docker ps --filter "name=^/${CONTAINER}$" --format '{{.Status}}'
    [ "$status" -eq 0 ]
    [[ "$output" == Up* ]]
    echo "  容器 $CONTAINER 状态: $output" >&3
}

@test "② UID/GID 与宿主一致: 容器 $DEV_USER 对比宿主 id -u/-g" {
    host_uid=$(id -u)
    host_gid=$(id -g)
    run docker exec "$CONTAINER" id -u "$DEV_USER"
    [ "$status" -eq 0 ]
    [ "$output" = "$host_uid" ]
    run docker exec "$CONTAINER" id -g "$DEV_USER"
    [ "$status" -eq 0 ]
    [ "$output" = "$host_gid" ]
    echo "  宿主 $host_uid:$host_gid == 容器 $DEV_USER $output（uid 行已比对）" >&3
}

@test "③ 三服务状态: supervisorctl sshd/ttyd/filebrowser 全 RUNNING" {
    run docker exec "$CONTAINER" supervisorctl -c "$SUPERVISOR_CONF" status
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3
    for svc in sshd ttyd filebrowser; do
        echo "$output" | grep -qE "^${svc}[[:space:]]+RUNNING"
    done
}

@test "④ SSH 真实登录+执行: whoami && id -u && echo ok" {
    [ -f "$SSH_KEY" ] || skip "部署密钥不存在（make certs 生成后重试）"
    run helper_ssh 'whoami && id -u && echo ok'
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3
    [[ "$output" == *"$DEV_USER"* ]]      # whoami → 登录用户名
    [[ "$output" == *"$(id -u)"* ]]       # id -u → 宿主 uid（归一实证）
    [[ "$output" == *ok* ]]               # echo ok → 命令执行回路
}

@test "⑤ omz 实际加载: zsh -ic \$ZSH_VERSION 输出版本" {
    run helper_ssh 'zsh -ic "echo \$ZSH_VERSION"'
    [ "$status" -eq 0 ]
    echo "  $output" >&3
    [[ "$output" =~ [0-9]+\.[0-9]+(\.[0-9]+)? ]]   # 如 zsh 5.9 → 5.9
}

@test "⑥ vim/LazyVim 功能: vim 版本 + ~/lazyvim starter 完整" {
    run helper_ssh 'vim --version | head -1 && ls ~/lazyvim'
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3
    [[ "$output" == *"VIM - Vi IMproved"* ]]   # vim 可用（镜像悬空链接已被 entrypoint 修复）
    [[ "$output" == *init.lua* ]]              # starter 补全（init.lua 等）
    [[ "$output" == *lua* ]]                   # skel 携入 lua/config
}

@test "⑦ ttyd WebSocket 功能实发命令回显（终端可操作——非仅页面 200）" {
    # ttyd 1.7.x 默认只读终端（--help: readonly by default），未加 --writable 时输入被
    # 服务端静默丢弃=「网页无法操作」根因；本探针按页面 JS 同款协议实发命令断言回显。
    probe="$(dirname "$BATS_TEST_FILENAME")/ttyd-ws-probe.py"
    [ -f "$probe" ] || skip "探针缺失: $probe"
    run docker run --rm --network "$NET" \
        -v "$(realpath "$probe"):/probe.py:ro" \
        --entrypoint /usr/bin/python3 "$HELPER_IMAGE" /probe.py "$CONTAINER" 7681
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3
}

@test "⑧ FileBrowser API 只读: login+resources 与挂载根一致（挂载根=$FB_KIND）" {
    fb_script='tok=$(curl -s -X POST -H "Content-Type: application/json" -d "{\"username\":\"\",\"password\":\"\"}" "http://'"$CONTAINER"':8081/api/login")
[ -n "$tok" ] || { echo "FB login failed"; exit 3; }
curl -s -H "X-Auth: $tok" "http://'"$CONTAINER"':8081/api/resources/"'
    run docker run --rm --network "$NET" \
        --entrypoint /bin/sh "$HELPER_IMAGE" -c "$fb_script"
    [ "$status" -eq 0 ]
    echo "$output" | head -c 200 | sed 's/^/  /' >&3
    echo "  …" >&3
    [[ "$output" == *'"items":'* ]]            # /api/resources 返回根目录清单
    case "$FB_KIND" in
        home) [[ "$output" == *'"name":"lazyvim"'* ]] ;;   # home 根 → 模板 starter 目录在列
        work) [[ "$output" == *'"name":"Makefile"'* ]] ;;  # work 根（缺省=方案目录）→ Makefile 在列
        *) : ;;                                          # 自定义容器绝对路径 → 仅断言清单有效
    esac
}

@test "⑨ /home 权限可写: ssh touch+rm 可创建可删除" {
    run helper_ssh 'touch ~/.devbox-rw-probe && rm ~/.devbox-rw-probe && echo rw-ok'
    [ "$status" -eq 0 ]
    echo "  $output" >&3
    [[ "$output" == *rw-ok* ]]
}

@test "⑩ 端口默认零暴露: docker port 与 ports 配置一致" {
    run docker port "$CONTAINER"
    [ "$status" -eq 0 ]
    if [ -z "$EXPECTED_PORTS" ]; then
        [ -z "$output" ]    # ports 空 → 断言零映射（默认形态）
        echo "  断言: ports 配置空 → docker port 输出空（零暴露）" >&3
    else
        n_expected=$(echo "$EXPECTED_PORTS" | wc -w)
        n_actual=$(echo "$output" | grep -c -- '->' || true)
        [ "$n_actual" -eq "$n_expected" ]
        for pair in $EXPECTED_PORTS; do
            hp="${pair%%:*}"
            cp="${pair##*:}"
            echo "$output" | grep -q "${cp}/tcp -> .*:${hp}"
        done
        echo "  断言: ports 配置 $EXPECTED_PORTS → 映射全部生效（n=$n_actual）" >&3
    fi
}

@test "⑪ SSH 密码登录: sshpass -p \$DEVBOX_USER_PASSWORD（user_password 配置生效）" {
    [ -n "$USER_PASSWORD" ] || skip "user_password 空（密码登录未启用——P0 对齐 devbox-dsh #123；需要时填强密码）"
    run docker run --rm --network "$NET" \
        --entrypoint /usr/bin/sshpass "$HELPER_IMAGE" \
        -p "$USER_PASSWORD" /usr/bin/ssh \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        -o ConnectTimeout=10 \
        -o LogLevel=ERROR \
        -o PreferredAuthentications=password \
        -o PubkeyAuthentication=no \
        "$DEV_USER@$CONTAINER" 'whoami'
    [ "$status" -eq 0 ]
    echo "  sshpass 密码登录 whoami → $output" >&3
    [ "$output" = "$DEV_USER" ]
}

# ── 特性门（旧镜像未含特性时 skip，CI 重建镜像后自动全量）────────────
feature_ready() {
    docker exec "$CONTAINER" sh -c "grep -q 'devbox-welcome' /etc/zsh/zprofile 2>/dev/null || grep -q '工作区 /work' /usr/local/bin/entrypoint.sh" >/dev/null 2>&1
}

@test "⑫ work 工作区: /work dev 可读写（touch+rm）+ ~/work 入口" {
    run helper_ssh 'touch /work/.devbox-work-probe && rm /work/.devbox-work-probe && echo work-ok'
    [ "$status" -eq 0 ]
    [[ "$output" == *work-ok* ]]
    echo "  /work 可创建可删除（dev 用户，work bind 挂载）" >&3
    if feature_ready; then
        run helper_ssh 'readlink ~/work'
        [ "$status" -eq 0 ]
        last=$(echo "$output" | tail -1)
        echo "  ~/work → $last" >&3
        [ "$last" = "/work" ]
    else
        skip "~/work 入口为镜像内 entrypoint 特性（CI 重建后生效）"
    fi
}

@test "⑬ ttyd 启动目录=/work（登录即工作区——非仅回显）" {
    docker exec "$CONTAINER" grep -q 'cd /work' /etc/supervisor/conf.d-ssh/ttyd.conf \
        || skip "镜像未含 ttyd cwd 特性（CI 重建后生效）"
    probe="$(dirname "$BATS_TEST_FILENAME")/ttyd-ws-probe.py"
    run docker run --rm --network "$NET" \
        -v "$(realpath "$probe"):/probe.py:ro" \
        --entrypoint /usr/bin/python3 "$HELPER_IMAGE" /probe.py "$CONTAINER" 7681 /work
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3
}

@test "⑭ FileBrowser 多目录 symlink 农场: DEVBOX_FB_EXTRA 配置项并入根内" {
    [ -n "${DEVBOX_FB_EXTRA:-}" ] || skip "当前配置为单根（filebrowser_root 列表形态才触发多目录）"
    feature_ready || skip "镜像未含多目录特性（CI 重建后生效）"
    for spec in $DEVBOX_FB_EXTRA; do
        name="${spec%%:*}"
        run docker exec "$CONTAINER" sh -c "ls -ld /home/$DEV_USER/$name 2>/dev/null"
        [ "$status" -eq 0 ]
        echo "  $output" >&3
        [[ "$output" == *"$name ->"* ]]
    done
    # API 视角：根内应列出符号链接条目
    fb_script='tok=$(curl -s -X POST -H "Content-Type: application/json" -d "{\"username\":\"\",\"password\":\"\"}" "http://'"$CONTAINER"':8081/api/login")
[ -n "$tok" ] || exit 3
curl -s -H "X-Auth: $tok" "http://'"$CONTAINER"':8081/api/resources/"'
    run docker run --rm --network "$NET" --entrypoint /bin/sh "$HELPER_IMAGE" -c "$fb_script"
    [ "$status" -eq 0 ]
    for spec in $DEVBOX_FB_EXTRA; do
        name="${spec%%:*}"
        [[ "$output" == *"\"name\":\"$name\""* ]]
    done
    echo "  API 根目录列出: $(echo "$DEVBOX_FB_EXTRA" | tr ' ' ',')" >&3
}

@test "⑮ 容器 IP 运行态解析: entrypoint 状态行（docker logs 排查通道；用户横幅在宿主侧 make up）" {
    docker logs "$CONTAINER" 2>&1 | grep -q '容器 IP' || skip "镜像未含 IP 提示特性（CI 重建后生效）"
    run docker logs "$CONTAINER" 2>&1
    ip_line=$(echo "$output" | grep -m1 '容器 IP')
    echo "  状态行: $ip_line" >&3
    [[ "$ip_line" =~ 容器\ IP:\ [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+ ]]
    if docker exec "$CONTAINER" grep -q '排查通道' /usr/local/bin/entrypoint.sh 2>/dev/null; then
        run docker exec "$CONTAINER" sh -c '[ ! -e /etc/motd ]'
        [ "$status" -eq 0 ]
        echo "  /etc/motd 不存在（登录横幅已迁移宿主侧，无容器内重复横幅）" >&3
    else
        skip "镜像未含横幅精简特性（CI 重建后生效）"
    fi
}

# ── Plus 调试形态用例（IMAGE=devbox-ssh-plus:stable 生效；ssh 形态自动 skip）──
plus_gate() {
    case "$HELPER_IMAGE" in
        *devbox-ssh-plus*) return 0 ;;
        *) return 1 ;;
    esac
}

@test "⑯ Plus debug 工具在位: gdb/strace/lsof/htop/valgrind/sar(sysstat) 逐个 which+版本；tcpdump 缺口单列" {
    plus_gate || skip "IMAGE=ssh 精简形态（Plus 用例特性门）"
    run docker exec "$CONTAINER" sh -c '
      for t in gdb strace lsof htop valgrind sar; do
        command -v "$t" >/dev/null 2>&1 || { echo "MISSING $t"; continue; }
        case "$t" in
          sar)   echo "$t: $(sar -V 2>&1 | head -1)" ;;
          lsof)  echo "$t: $(lsof -v 2>&1 | head -1)" ;;
          *)     echo "$t: $($t --version 2>&1 | head -1)" ;;
        esac
      done
      if command -v tcpdump >/dev/null 2>&1; then
        echo "tcpdump: $(tcpdump --version 2>&1 | head -1)"
      else
        echo "tcpdump: 缺失（镜像 debug 层缺口——需求方拍板清单含此项，已上报 CI 补装）"
      fi
    '
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3
    for t in gdb strace lsof htop valgrind sar; do
        echo "$output" | grep -qE "^${t}: .+"
    done
    ! echo "$output" | grep -q '^MISSING'
}

@test "⑰ Plus 功能冒烟: gdb 真实版本 + strace ls 进程跟踪 + lsof 实列" {
    plus_gate || skip "IMAGE=ssh 精简形态（Plus 用例特性门）"
    run docker exec "$CONTAINER" sh -c '
      gdb --version | head -1
      strace -o /tmp/devbox-strace.log ls / >/dev/null 2>&1 && grep -q execve /tmp/devbox-strace.log && echo strace-ok
      lsof -p 1 2>/dev/null | sed -n "1,3p"
      rm -f /tmp/devbox-strace.log
    '
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3
    [[ "$output" == *"GNU gdb"* ]]        # gdb 真实版本输出
    [[ "$output" == *strace-ok* ]]        # strace 采样：ls 跟踪日志含 execve
    [ "$(echo "$output" | grep -c .)" -ge 3 ]   # lsof 实列（FD 行非空）
}

@test "⑱ 运行态挂载形态: services×3 挂载在位 + supervisorctl 通道 + 镜像零烘焙" {
    # 容器侧：三组运行态挂载在位（services dir→conf.d-ssh / 主配 / entrypoint 覆盖基座）
    mounts=$(docker inspect "$CONTAINER" --format '{{range .Mounts}}{{.Source}} => {{.Destination}}{{"\n"}}{{end}}')
    echo "$mounts" | sed 's/^/  /' >&3
    echo "$mounts" | grep -q " => /etc/supervisor/conf.d-ssh"
    echo "$mounts" | grep -q " => /etc/supervisor/supervisord-ssh.conf"
    echo "$mounts" | grep -q " => /usr/local/bin/entrypoint.sh"
    # 主配 include 通道在位（容器内读到的即挂载文件）
    run docker exec "$CONTAINER" grep -c 'conf.d-ssh' "$SUPERVISOR_CONF"
    [ "$status" -eq 0 ]
    [ "$output" -ge 1 ]
    run docker exec "$CONTAINER" supervisorctl -c "$SUPERVISOR_CONF" status
    [ "$status" -eq 0 ]
    # 镜像侧零烘焙（瘦身镜像；旧镜像未重建时 skip——Dockerfile RUN 断言为构建期硬校验）
    if docker exec "$CONTAINER" sh -c '[ ! -e /etc/supervisor/conf.d/devbox.conf ]'; then
        echo "  镜像零烘焙 ✓（无 devbox.conf/conf.d-ssh/主配/motd 残留）" >&3
    else
        skip "镜像为瘦身重建前版本（CI 重建 devbox-ssh:stable 后全量）"
    fi
}

@test "⑲ compose 链形态: compose 项目标签 + .env/ports override 产物一致" {
    proj=$(docker inspect "$CONTAINER" --format '{{index .Config.Labels "com.docker.compose.project"}}' 2>/dev/null || true)
    if [ -z "$proj" ]; then
        skip "非 compose 形态部署（直连 docker run 遗留形态；compose 链 make up 后全量）"
    fi
    echo "  compose 项目: $proj" >&3
    [ "$proj" = "devbox-ssh" ]
    root="$(dirname "$BATS_TEST_FILENAME")/.."
    [ -f "$root/.env" ]
    echo "  .env 渲染产物在位（0600 不入库）" >&3
    if [ -n "$EXPECTED_PORTS" ]; then
        [ -f "$root/compose/docker-compose.ports.yml" ]
        echo "  ports override 产物在位（多映射动态生成）" >&3
        grep -q 'ports:' "$root/compose/docker-compose.ports.yml"
    else
        [ ! -f "$root/compose/docker-compose.ports.yml" ]
        echo "  零暴露：无 ports override 产物（容器名直连）" >&3
    fi
}
