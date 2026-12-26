#!/usr/bin/env bats
# solutions/devbox-ssh/tests/devbox-ssh.bats —— devbox-ssh 功能实证（11 用例，全部只读）
#
# 运行：make test（推荐——自动注入 devbox-ssh.yaml 变量）或
#       DEVBOX_CONTAINER=devbox-ssh DEVBOX_DEV_USER=dev bats tests/devbox-ssh.bats
#
# 只读口径：不改变部署状态；临时 helper 容器（--network 同网 + --rm 即弃）仅作
# ssh/sshpass/curl/python 探针——零暴露模式下宿主无法直达容器端口，探针从容器网络
# 内部发起，同时实证「容器间容器名互通」；⑨ 的 touch+rm 在容器 HOME 内自清理。
# 输出：bats TAP 编号 + 用例名（①…⑪ 编号+测什么）+ 结果（ok/not ok）。
# 验收反馈新增：⑦=ttyd WebSocket 实发命令回显（终端可操作实证）；⑧=FileBrowser API
# login+resources 与挂载根一致；⑪=SSH 密码登录（sshpass）。

# ── 可注入变量（缺省=默认部署形态）────────────────────────────────
CONTAINER="${DEVBOX_CONTAINER:-devbox-ssh}"
DEV_USER="${DEVBOX_DEV_USER:-dev}"
SSH_KEY="${DEVBOX_SSH_KEY:-../.run/id_ed25519}"
USER_PASSWORD="${DEVBOX_USER_PASSWORD:-123}"
FB_KIND="${DEVBOX_FB_KIND:-home}"
EXPECTED_PORTS="${DEVBOX_PORTS:-}"
SUPERVISOR_CONF="/etc/supervisor/conf.d/devbox.conf"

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
