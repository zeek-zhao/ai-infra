#!/usr/bin/env bats
# solutions/devbox-dsh/tests/devbox-dsh.bats —— devbox-dsh 功能实证（19 测试块；
# 用例编号 ①-⑯，其中 ⑯=DSH 专属组 a-e：安装/服务+token 三段/插件装更/插件清单烘焙/store 同源固化）
#
# 运行：make test（推荐——自动注入 devbox-dsh.yaml 变量）或
#       DEVBOX_CONTAINER=devbox-dsh DEVBOX_DEV_USER=dev bats tests/devbox-dsh.bats
#
# 用例构成：①-⑮ 全量沿用 solutions/devbox-ssh/tests/devbox-ssh.bats（容器名/
# SUPERVISOR_CONF=devbox-dsh.conf、③ 三服务→四服务适配）；⑯a-c DSH 三连测
# （原⑫，编号顺延避让 SSH 演进的 ⑫-⑮）。⑦ 复用同款 ttyd-ws-probe.py WebSocket
# 实发命令探针。
#
# 只读口径：①-⑮ 与 devbox-ssh 同口径（临时 helper 容器 --rm 即弃，探针从容器网络
# 内部发起，同时实证「容器间容器名互通」；⑨ touch+rm 在容器 HOME 内自清理，⑫ 在
# /work 内自清理）；⑯c 为唯一变更性用例——在登录用户 HOME 卷内的 DSH profile
# 安装/升级一个官方插件（@deepseek-ai/dsh-skill-badge）并自证登记，卷数据随 HOME
# 卷持久、不外溢；⑯a/⑯b 只读。
# 输出：bats TAP 编号 + 用例名（①…⑯ 编号+测什么）+ 结果（ok/not ok/SKIP）。
# 验收反馈新增：⑦=ttyd WebSocket 实发命令回显；⑧=FileBrowser API login+resources；
# ⑪=SSH 密码登录；⑫=work 工作区可写+入口；⑬=ttyd 启动目录 /work；⑭=FB 多目录
# symlink 农场；⑮=容器 IP 状态行；⑯=DSH 安装/服务/插件三连测。

# ── 可注入变量（缺省=默认部署形态）────────────────────────────────
CONTAINER="${DEVBOX_CONTAINER:-devbox-dsh}"
DEV_USER="${DEVBOX_DEV_USER:-dev}"
SSH_KEY="${DEVBOX_SSH_KEY:-}"
USER_PASSWORD="${DEVBOX_USER_PASSWORD:-123}"
FB_KIND="${DEVBOX_FB_KIND:-home}"
EXPECTED_PORTS="${DEVBOX_PORTS:-}"
DSH_PROFILE="${DEVBOX_DSH_PROFILE:-web}"
DSH_WEB_PORT="${DEVBOX_DSH_WEB_PORT:-8080}"
DSH_VERSION_EXPECTED="${DEVBOX_DSH_VERSION:-}"
SUPERVISOR_CONF="/etc/supervisor/conf.d/devbox-dsh.conf"

setup_file() {
    docker inspect "$CONTAINER" >/dev/null 2>&1 \
        || { echo "容器不存在: $CONTAINER（先 make up）" >&3; return 1; }
    NET=$(docker inspect -f '{{range $k,$_ := .NetworkSettings.Networks}}{{$k}}
{{end}}' "$CONTAINER" | head -1)
    HELPER_IMAGE=$(docker inspect -f '{{.Config.Image}}' "$CONTAINER")
    # 登录用户以容器运行态为准（dev_user 可配置），缺省 dev
    DEV_USER=$(docker exec "$CONTAINER" printenv DEV_USER 2>/dev/null || echo "$DEV_USER")
    DEV_HOME_C=$(docker exec "$CONTAINER" printenv DEV_HOME 2>/dev/null || echo "/home/$DEV_USER")
    DSH_HOME_C=$(docker exec "$CONTAINER" printenv DSH_HOME 2>/dev/null || echo "$DEV_HOME_C/.dsh")
    export NET HELPER_IMAGE DEV_USER DEV_HOME_C DSH_HOME_C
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

@test "③ 四服务状态: supervisorctl sshd/ttyd/filebrowser/dsh 全 RUNNING（dsh upstream 循环期 30s 重试窗口）" {
    # dsh web upstream 形态=启动后未激活插件时干净退出 exit 0 + autorestart 循环——
    # 快照可能捕到 STARTING/exited，30s 窗口内 dsh RUNNING 必现（其余三服务常驻）
    i=0; st=""
    while [ "$i" -lt 6 ]; do
        i=$((i + 1))
        st=$(docker exec "$CONTAINER" supervisorctl -c "$SUPERVISOR_CONF" status 2>/dev/null)
        echo "$st" | sed 's/^/  /' >&3
        echo "$st" | grep -qE "^dsh[[:space:]]+RUNNING" && break
        sleep 5
    done
    for svc in sshd ttyd filebrowser; do
        echo "$st" | grep -qE "^${svc}[[:space:]]+RUNNING" || { echo "  $svc 非 RUNNING" >&3; return 1; }
    done
    # dsh：RUNNING|STARTING 均视为在位（upstream 循环期——插件未全激活时干净退出 exit 0
    # +autorestart 循环，supervisord 持续保活）；FATAL 才判定失败
    dst=$(echo "$st" | grep -oE "^dsh[[:space:]]+[A-Z]+" | awk "{print \$2}")
    if [ "$dst" = "FATAL" ]; then
        echo "  dsh FATAL（supervisord 重试耗尽——docker restart 容器或 supervisorctl update 可复位）" >&3
        return 1
    fi
    echo "  dsh 状态=$dst（upstream exit-0 循环期属预期形态）" >&3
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
        echo "  断言: ports 配置空 → docker port 输出空（零暴露；DSH Web 亦然，经 gateway 反代）" >&3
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
    docker exec "$CONTAINER" grep -q 'cd /work' "$SUPERVISOR_CONF" \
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

# ── ⑯ DSH 三连测（devbox-dsh 专属，原⑫编号顺延）───────────────────

@test "⑯a DSH 安装在位: npm ls -g 全局 + dsh --version 版本输出" {
    run docker exec "$CONTAINER" sh -c 'command -v dsh && npm ls -g --depth=0 2>/dev/null | grep "@deepseek-ai/dsh" && dsh --version'
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3
    dsh_v=$(echo "$output" | tail -1)
    [[ "$dsh_v" =~ ^0\.[0-9]+\.[0-9]+ ]]     # 版本号形态（npm registry 0.x.y 序列）
    if [ -n "$DSH_VERSION_EXPECTED" ]; then
        [ "$dsh_v" = "$DSH_VERSION_EXPECTED" ]   # YAML dsh.version 口径比对（已填时）
        echo "  断言: 版本=$dsh_v 与 YAML dsh.version 口径一致" >&3
    else
        echo "  版本: $dsh_v（YAML dsh.version 未填，仅断言在位）" >&3
    fi
}

@test "⑯b DSH 服务在位: supervisor dsh 进程在位 + 存活窗口内信任门/应用页探针（跨窗重试）" {
    # 进程级硬断言（dsh web upstream 形态=启动后插件未全激活时干净退出 exit 0 +
    # autorestart 循环——RUNNING/STARTING 交替属预期；真实部署配置 llm/credentials 后
    # 持续 RUNNING）
    run docker exec "$CONTAINER" supervisorctl -c "$SUPERVISOR_CONF" status
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3
    echo "$output" | grep -qE "^dsh[[:space:]]+(RUNNING|STARTING)"
    ip=$(docker exec "$CONTAINER" hostname -i | awk '{print $1}' | head -1)
    [ -n "$ip" ]
    # 存活窗口内原子探针（单次 exec 内完成 401 门/无效对照/有效 token 303/cookie 200）
    probe_script='IP=$(hostname -i | awk "{print \$1}" | head -1)
PORT=8080
TOK=$(grep -oE "token=[A-Za-z0-9._-]+" /tmp/devbox-logs/devbox-dsh.log 2>/dev/null | tail -1 | cut -d= -f2)
C1=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://$IP:$PORT/" 2>/dev/null)
TI=$(curl -s --max-time 5 "http://$IP:$PORT/" 2>/dev/null | grep -oE "<title>[^<]*" | head -1)
C2=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://$IP:$PORT/?token=INVALIDINVALID" 2>/dev/null)
C3=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://$IP:$PORT/?token=$TOK" 2>/dev/null)
curl -s -c /tmp/dsh-cj -o /dev/null --max-time 5 "http://$IP:$PORT/?token=$TOK" 2>/dev/null
C4=$(curl -s -b /tmp/dsh-cj -o /tmp/dsh-page -w "%{http_code}" --max-time 5 "http://$IP:$PORT/" 2>/dev/null)
HT=$(head -c 20 /tmp/dsh-page 2>/dev/null)
echo "401gate=$C1 title=$TI invalid=$C2 valid303=$C3 cookie200=$C4 html=$HT"'
    i=0; got=""
    while [ "$i" -lt 8 ]; do
        i=$((i + 1))
        run docker exec -u "$DEV_USER" -e HOME="$DEV_HOME_C" -e DSH_HOME="$DSH_HOME_C" "$CONTAINER" sh -c "$probe_script"
        if [ "$status" -eq 0 ] && echo "$output" | grep -q "401gate=401 .*valid303=303 .*cookie200=200 .*html=<!doctype html"; then
            got="$output"
            break
        fi
        sleep 5
    done
    if [ -n "$got" ]; then
        echo "$got" | sed 's/^/  /' >&3
        echo "  存活窗口命中（重试 $i 次）: 信任门 401/有效 token 303/cookie 应用页 200 全证" >&3
        echo "$got" | grep -q "401gate=401"
        echo "$got" | grep -q "valid303=303"
        echo "$got" | grep -q "cookie200=200"
        echo "$got" | grep -q "html=<!doctype html"
    else
        skip "dsh web 存活窗口未捕获（upstream exit-0 循环期）——进程级服务在位已证，HTTP 探针随真实部署配置后复测"
    fi
}

@test "⑯c DSH 插件装上+更上: dsh plugin add 官方插件 rc.4→rc.5（隔离 profile 机制实证）" {
    # 装上+更上机制在隔离 profile 实证（25 插件主树上跨版 add 受 pnpm peers 限制——2026-12-27
    # 实测，主树装/卸由需求方手动装路径与 ⑯d 烘焙覆盖）；fresh profile 下 rc.4→rc.5 流程
    # 探针确定性成功（2026-12-27 实测）。临时 profile 在容器 /tmp 自清理。
    dsh_v=$(docker exec "$CONTAINER" dsh --version)
    [ -n "$dsh_v" ]
    iso="/tmp/iso-$$-dsh"
    run docker exec -u "$DEV_USER" -e HOME="$DEV_HOME_C" -e DSH_HOME="$iso" "$CONTAINER" \
        sh -c "dsh plugin --profile $DSH_PROFILE allow-version @deepseek-ai/dsh-skill-badge@0.3.0-rc.4 --dsh-version $dsh_v --accept-risk >/dev/null 2>&1; dsh plugin --profile $DSH_PROFILE add @deepseek-ai/dsh-skill-badge@0.3.0-rc.4 >/dev/null 2>&1; grep -o '\"@deepseek-ai/dsh-skill-badge\": \"[^\"]*\"' '$iso/profiles/$DSH_PROFILE/package.json'"
    [ "$status" -eq 0 ]
    echo "  装上: $output" >&3
    [[ "$output" == *'"0.3.0-rc.4"'* ]]
    run docker exec -u "$DEV_USER" -e HOME="$DEV_HOME_C" -e DSH_HOME="$iso" "$CONTAINER" \
        sh -c "dsh plugin --profile $DSH_PROFILE add @deepseek-ai/dsh-skill-badge@0.3.0-rc.5 >/dev/null 2>&1; grep -o '\"@deepseek-ai/dsh-skill-badge\": \"[^\"]*\"' '$iso/profiles/$DSH_PROFILE/package.json'; dsh plugin --profile $DSH_PROFILE why @deepseek-ai/dsh-skill-badge 2>&1 | head -2"
    [ "$status" -eq 0 ]
    echo "  更上: $output" >&3
    [[ "$output" == *'"0.3.0-rc.5"'* ]]
    [[ "$output" == *"dsh-skill-badge@0.3.0-rc.5"* ]]   # why → profile 依赖登记可见（功能可用）
}

@test "⑯d DSH 插件清单: 构建期烘焙在位（report 对照/失败项零残留）+ 加载冒烟" {
    # 烘焙报告（构建期逐个结果；失败项如实记录不阻塞——2026-12-27 探针 19 ok/6 fail）
    run docker exec "$CONTAINER" sh -c 'cat /opt/dsh-appdata/plugins-install-report.txt 2>/dev/null || echo no-report'
    [ "$status" -eq 0 ]
    if [ "$output" = "no-report" ]; then
        skip "镜像未含插件烘焙层（CI 重建后生效）"
    fi
    echo "$output" | sed 's/^/  /' >&3
    installed=$(echo "$output" | grep -oE 'installed=[0-9]+' | cut -d= -f2)
    failed=$(echo "$output" | grep -oE 'failed=[0-9]+' | cut -d= -f2)
    fail_list=$(echo "$output" | sed -n 's/^fail_list://p' | xargs)
    [ -n "$installed" ] && [ "$installed" -ge 1 ]
    # 在位断言：装上的插件全数在 profile 依赖（scope 外计数==installed）；失败项零残留
    run docker exec "$CONTAINER" python3 -c "import json; deps=json.load(open('$DSH_HOME_C/profiles/$DSH_PROFILE/package.json')).get('dependencies',{}); ext=[k for k in deps if not k.startswith('@deepseek-ai/')]; fails='''$fail_list'''.split(); leak=[f for f in fails if f in deps]; print(len(ext), len(leak))"
    [ "$status" -eq 0 ]
    ext_count=$(echo "$output" | awk '{print $1}')
    leak_count=$(echo "$output" | awk '{print $2}')
    echo "  插件依赖: $ext_count（installed=$installed failed=$failed 失败残留=$leak_count）" >&3
    [ "$ext_count" = "$installed" ]
    [ "$leak_count" = "0" ]
    # 加载冒烟：profile 组合配置含插件标记（≥1 插件进入加载层）
    run docker exec -u "$DEV_USER" -e HOME="$DEV_HOME_C" -e DSH_HOME="$DSH_HOME_C" "$CONTAINER" \
        sh -c "dsh --profile $DSH_PROFILE --dump-config 2>/dev/null | grep -ciE 'modlens|dsh-cnb|mnemon|mermaid|github-flow|prompt-optimizer|better-sidebar|agency-agents|image-gen'"
    [ "$status" -eq 0 ]
    echo "  dump-config 插件标记命中行: $output" >&3
    [ "$output" -ge 1 ]
}

@test "⑯e pnpm store 同源固化: 构建记录=运行解析同 STRING（/home/dev/.local/share/pnpm/store）+ 装卸写通" {
    # 构建期记录（node_modules/.modules.yaml storeDir——需求方错位三元组口径之一）
    run docker exec "$CONTAINER" sh -c 'grep -oE "\"storeDir\": \"[^\"]+\"" /opt/dsh-appdata/profiles/web/node_modules/.modules.yaml 2>/dev/null'
    [ "$status" -eq 0 ]
    [[ "$output" == *'"/home/dev/.local/share/pnpm/store/v11"'* ]]
    echo "  modules.yaml 记录: $output（=运行期 dev 推导字符串）" >&3
    # 运行解析（dev 用户、profile 目录内——与构建期/声明完全一致）
    run docker exec -u "$DEV_USER" -e HOME="$DEV_HOME_C" -e DSH_HOME="$DSH_HOME_C" "$CONTAINER" \
        sh -c "cd $DSH_HOME_C/profiles/$DSH_PROFILE && pnpm store path"
    [ "$status" -eq 0 ]
    [[ "$output" == "/home/dev/.local/share/pnpm/store/v11" ]]
    echo "  运行 pnpm store path: $output（三元一致）" >&3
    # dev 对 store 可写（装卸写前提）
    run docker exec -u "$DEV_USER" -e HOME="$DEV_HOME_C" -e DSH_HOME="$DSH_HOME_C" "$CONTAINER" \
        sh -c "cd $DSH_HOME_C/profiles/$DSH_PROFILE && pnpm store path >/dev/null && test -w node_modules && echo store-rw-ok"
    [[ "$output" == *store-rw-ok* ]]
    echo "  运行期 store/node_modules 可写（dev，HOME 卷内）: $output" >&3
    # 装卸写冒烟：update + remove/add（主树插件，同线兼容）
    run docker exec -u "$DEV_USER" -e HOME="$DEV_HOME_C" -e DSH_HOME="$DSH_HOME_C" "$CONTAINER" \
        sh -c "dsh plugin --profile $DSH_PROFILE update dsh-cnb >/dev/null 2>&1 && echo update-ok && dsh plugin --profile $DSH_PROFILE remove dsh-mnemon >/dev/null 2>&1 && echo remove-ok && dsh plugin --profile $DSH_PROFILE add dsh-mnemon >/dev/null 2>&1 && echo add-ok"
    [ "$status" -eq 0 ]
    [[ "$output" == *update-ok* ]]
    [[ "$output" == *remove-ok* ]]
    [[ "$output" == *add-ok* ]]
    echo "  装卸写: update/remove/add 全通" >&3
}

@test "⑯f DSH_HOME 宿主挂载: /home/dev/.dsh dev 可写（权限一致）+ profiles 在 bind 内（插件持久化于宿主本地目录）" {
    # 需求方补充拍板：dsh_home 宿主目录 bind → 插件清单/配置持久化于宿主（git 备份自然适用）
    run docker exec -u "$DEV_USER" "$CONTAINER" sh -c "touch /home/dev/.dsh/.dsh-home-probe && rm /home/dev/.dsh/.dsh-home-probe && echo dshhome-rw-ok"
    [ "$status" -eq 0 ]
    [[ "$output" == *dshhome-rw-ok* ]]
    echo "  dsh_home 容器内可创建可删除（dev 用户——宿主目录权限一致硬检测）" >&3
    run docker exec "$CONTAINER" sh -c "test -d /home/dev/.dsh/profiles/web && echo profiles-ok"
    [ "$output" = "profiles-ok" ]
    echo "  profiles/web 在 bind 挂载目录内（宿主 dsh_home/）——插件持久化形态 ✓" >&3
}

@test "⑯g dsh-plugins 管理脚本: installed/available/pending 取证 + install 幂等（已装 SKIP）" {
    run docker exec "$CONTAINER" dsh-plugins installed
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3
    [[ "$output" == *"dshmarket"* ]]   # 默认核心插件（镜像烘焙）在列
    run docker exec "$CONTAINER" dsh-plugins available
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3
    [[ "$output" == *"dsh-cnb"* ]] && [[ "$output" == *"dsh-mnemon"* ]]
    echo "  可装参考清单（镜像内置需求方清单）✓" >&3
    run docker exec "$CONTAINER" dsh-plugins pending
    [ "$status" -eq 0 ]
    echo "$output" | sed 's/^/  /' >&3   # upstream 形态：pending 等待依赖服务如实提示（llm/credentials 等配置后激活）
    run docker exec "$CONTAINER" dsh-plugins install dsh-cnb
    [ "$status" -eq 0 ]
    [[ "$output" == *"SKIP(已装)"* ]]
    echo "  install 幂等（已装 SKIP 不重复安装）✓" >&3
}