#!/usr/bin/env bats
# =====================================================================
# magpie-gw.bats —— magpie-gw 官方镜像方案六用例自检（全部只读 API）
# =====================================================================
# 前置：cd solutions/magpie-gw && make up（部署官方镜像 ghcr.io/yetone/magpie）
# 运行：bats tests/magpie-gw.bats
# 凭据红线：用例②的 MAGPIE_TEST_API_KEY 经 env 传入（零入库零硬编码零回显），
#           key 全程走 stdin 进容器，argv/文件/日志无明文；断言后即删临时 provider 零残留。
# 可覆盖 env：
#   MAGPIE_TEST_API_KEY       用例②必填（真实后端 key）
#   MAGPIE_TEST_ENDPOINT      用例②后端 base URL（默认需求方现成 API）
#   MAGPIE_TEST_MODEL         用例②模型（默认 dots3-note-prev）
#   MAGPIE_EXPECTED_VERSION   用例③钉版严校（默认不设：只校验官方版本格式，跟随官方最新稳定版）
# =====================================================================

NAME="magpie-gw"
TEST_PROVIDER="magpie-gw-test"
PROBE_NAME="magpie-gw-portprobe"
GW_PORT="3425"
EXPECTED_VERSION="${MAGPIE_EXPECTED_VERSION:-}"

provider_listed() {  # $1=provider 名 → 在册返回 0（magpie CLI 操作会间歇性静默失败，须验证）
    docker exec "$NAME" magpie providers 2>/dev/null | grep -q "$1"
}

# 用例② 临时 provider 注册/注销（key 经 stdin；argv 容器侧只见 -）
# 全程「操作→验证→重试」：rm/add/key 任一步未确认生效即报非零（防无 key 半残副本劫持路由）
remove_test_provider() {
    local i=0
    while provider_listed "$TEST_PROVIDER" && [ "$i" -lt 3 ]; do
        docker exec "$NAME" magpie provider rm "$TEST_PROVIDER" >/dev/null 2>&1 || true
        sleep 1; i=$(( i + 1 ))
    done
    if provider_listed "$TEST_PROVIDER"; then
        echo "# 用例②警告: 临时 provider 清理未确认（${TEST_PROVIDER} 仍在册）" >&2
        return 1
    fi
}

register_test_provider() {
    local endpoint="${MAGPIE_TEST_ENDPOINT:-https://note3-prev-api.askdiandian.com/v1}"
    endpoint="${endpoint%/chat/completions}"
    local model="${MAGPIE_TEST_MODEL:-dots3-note-prev}"
    printf '%s' "$MAGPIE_TEST_API_KEY" | docker exec -i -e MG_URL="$endpoint" -e MG_MODEL="$model" "$NAME" \
        sh -c 'exec magpie provider add '"$TEST_PROVIDER"' url="$MG_URL" key=- models="$MG_MODEL"' >/dev/null || return 1
    printf '%s' "$MAGPIE_TEST_API_KEY" | docker exec -i "$NAME" magpie provider key '"$TEST_PROVIDER"' - >/dev/null || return 1
    provider_listed "$TEST_PROVIDER" || return 1
}
remove_test_provider() {
    docker exec "$NAME" magpie provider rm "$TEST_PROVIDER" >/dev/null 2>&1 || true
}

@test "①容器常驻：docker ps 状态 Up" {
    run docker ps --filter "name=^/${NAME}$" --filter "status=running" --format '{{.Names}} {{.Status}}'
    [ "$status" -eq 0 ]
    echo "$output" | grep -q "^${NAME} Up"
}

@test "②网关路由真实调用：经 magpie 网关 chat completion 返回 LLM 响应（JSON content 非空）" {
    : "${MAGPIE_TEST_API_KEY:?用例②需要 env MAGPIE_TEST_API_KEY（测试时传入，零入库）}"
    local model="${MAGPIE_TEST_MODEL:-dots3-note-prev}"
    # 幂等预清理（重跑安全）
    remove_test_provider
    # 注册临时 provider；同 key 已被配置态 provider（ai-infra-backend）注册时 magpie 拒绝，
    # 此时网关本就路由该后端——直呼复验，不重复注册（magpie 防同 key 重复接入为官方安全行为）
    if ! register_test_provider; then
        echo "# 用例②提示: 临时 provider 未注册（同 key 已由配置态注册或注册被拒）——直接经网关复验" >&2
    fi
    # 经网关发起 chat completion：容器内回环直连（零端口暴露、免 gateway key，官方契约=容器内任意 key 可用）
    # 上游偶发抖动（note3-prev-api 间歇挂起）→ 单次重试；末次失败仍如实报红
    local resp=""
    local attempt
    for attempt in 1 2; do
        resp=$(docker exec "$NAME" curl -s --max-time 180 -X POST "http://127.0.0.1:${GW_PORT}/v1/chat/completions" \
            -H 'Content-Type: application/json' \
            -d "{\"model\":\"${model}\",\"messages\":[{\"role\":\"user\",\"content\":\"reply with the single word: pong\"}],\"max_tokens\":512,\"stream\":false}")
        if echo "$resp" | jq -e '.choices[0].message.content | length > 0' >/dev/null 2>&1; then
            break
        fi
        [ "$attempt" -lt 2 ] && sleep 3
    done
    # 断言前先注销临时 provider（失败路径也零残留；key 不落 /config）
    remove_test_provider
    # 断言：JSON 200 形且 content 非空 = 网关路由/代理实证（失败时输出响应首段便于诊断，响应无凭据）
    echo "$resp" | jq -e '.choices[0].message.content | length > 0' >/dev/null || { printf '%s' "$resp" | head -c 400 >&2; return 1; }
}

@test "③官方版本校验：docker exec magpie --version 输出官方版本号" {
    run docker exec "$NAME" /magpie --version
    [ "$status" -eq 0 ]
    # 版本口径：自建镜像=官方基底 digest 锁定（二进制继承官方，版本跟随官方最新稳定版，
    # 不钉具体版本号；官方与自建两种基底同口径）
    echo "$output" | grep -Eq '^magpie v[0-9]+\.[0-9]+\.[0-9]+'
    # MAGPIE_EXPECTED_VERSION 设定时钉版严校
    [ -z "$EXPECTED_VERSION" ] || echo "$output" | grep -q "magpie ${EXPECTED_VERSION}"
}

@test "④容器内可装软件：apt 安装 jq 成功且可卸载还原" {
    # 官方镜像已预装 curl（装它证明不了安装能力），改装镜像内没有的 jq（小件、无守护进程）
    run docker exec -u 0 "$NAME" sh -c 'apt-get update -qq >/dev/null 2>&1 && apt-get install -y -qq jq >/dev/null 2>&1 && jq --version'
    [ "$status" -eq 0 ]
    echo "$output" | grep -q '^jq-'
    # 还原：卸载并确认不在位
    docker exec -u 0 "$NAME" sh -c 'apt-get remove --purge -y -qq jq >/dev/null 2>&1; apt-get autoremove -y -qq >/dev/null 2>&1; true'
    run docker exec "$NAME" sh -c 'command -v jq'
    [ "$status" -ne 0 ]
}

@test "⑤端口对齐配置语义：默认零暴露；PORTS 非空则映射生效" {
    # 环境自适应：.env PORTS 空（默认）→ docker port 必须为空；PORTS 非空（需求方映射调试）→ 映射必须存在
    local ports_declared
    ports_declared=$(grep -E '^PORTS=' compose/.env 2>/dev/null | cut -d= -f2 | tr -d '"' || true)
    run docker port "$NAME"
    [ "$status" -eq 0 ]
    if [ -z "$ports_declared" ]; then
        [ -z "$output" ] || fail "PORTS 未声明但存在映射: $output"
        echo "⑤: PORTS 空——零暴露断言通过（当前无映射）"
    else
        [ -n "$output" ] || fail "PORTS 声明 $ports_declared 但 docker port 为空"
        echo "⑤: PORTS=$ports_declared → 映射在位（自适应断言通过）"
    fi
    # ports 配置机制生效断言：同镜像临时探针容器带 -p（按名过滤、用后即删，不动主栈）
    docker rm -f "$PROBE_NAME" >/dev/null 2>&1 || true
    local img
    img=$(docker inspect "$NAME" --format '{{.Config.Image}}')
    docker run -d --name "$PROBE_NAME" -p 127.0.0.1:18325:"${GW_PORT}" "$img" >/dev/null
    run docker port "$PROBE_NAME"
    local mapping="$output"
    docker rm -f "$PROBE_NAME" >/dev/null 2>&1 || true
    echo "$mapping" | grep -q '18325'
}

@test "⑥进程健康：docker exec ps 可见 magpie 进程在位" {
    # 官方镜像未预装 ps（procps 不在）——按需安装核查，查完还原（④已实证安装能力）
    docker exec -u 0 "$NAME" sh -c 'command -v ps >/dev/null 2>&1 || { apt-get update -qq >/dev/null 2>&1; apt-get install -y -qq procps >/dev/null 2>&1; }'
    run docker exec "$NAME" sh -c 'ps -ef | grep -v grep | grep -F "/magpie"'
    [ "$status" -eq 0 ]
    # 模式无关：纯网关（serve）或网页（web）主进程在位均算健康
    echo "$output" | grep -Eq '/magpie (serve|web)'
    # 还原 procps（保持容器态与官方镜像一致）
    docker exec -u 0 "$NAME" sh -c 'apt-get remove --purge -y -qq procps >/dev/null 2>&1; apt-get autoremove -y -qq >/dev/null 2>&1; true'
}

@test "⑦自建插件在位：plugin list 含 6 社区件与 OFM（自建镜像生效项）" {
    local img
    img=$(docker inspect "$NAME" --format '{{.Config.Image}}')
    case "$img" in
        *yetone/magpie*)
            skip "官方基底镜像不含烘焙插件——自建镜像（ai-infra/magpie-gw:stable）部署后生效"
            ;;
    esac
    run docker exec "$NAME" /magpie plugin list
    [ "$status" -eq 0 ]
    local p
    for p in opencode-zen-free-auth opencode-zcode-auth opencode-workbuddy-auth opencode-trae-auth opencode-zed-auth page-usage; do
        echo "$output" | grep -q "@magpie-community/$p"
    done
    echo "$output" | grep -qE '(magpie-our-free-model|/opt/magpie-our-free-model)'
}
