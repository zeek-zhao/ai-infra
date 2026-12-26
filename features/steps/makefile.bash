#!/bin/bash
# features/steps/makefile.bash —— Makefile 一键启动步骤（运行时集成；需 docker+make）

MAKEFILE_DIR="$CORE_ROOT/solutions/gateway"


step_given_Makefile_配置变量已就绪() {
  command -v make >/dev/null 2>&1 || fail "make 不可用（运行时前置）"
  bash "$CORE_ROOT/docker/gateway/certgen.sh" "$RUNTIME_CERTS" gw.local >/dev/null 2>&1 \
    || fail "certgen 失败"
  docker network create "$RUNTIME_NET" >/dev/null 2>&1 || true
}


step_when_执行_make_up() {
  # Runfile 目标包装 deploy_suite_run（读 gateway.yaml 唯一源→渲染变量→deploy --config）
  # BDD 语境：独立 gateway.yaml 副本（sample cp + <ORG> 填实），零污染仓树
  local cfg="$RUNTIME_CERTS/../gateway-config.yaml"
  if [ ! -f "$cfg" ]; then
    cp "$MAKEFILE_DIR/gateway.sample.yaml" "$cfg"
    sed -i 's|<ORG>|zeek-zhao|g' "$cfg"
  fi
  cd "$MAKEFILE_DIR"
  DEPLOY_ROOT="/tmp/gw-makefile-deploy" \
  CONFIG_YAML="$cfg" \
  make up DEPLOY_ROOT="/tmp/gw-makefile-deploy" CONFIG_YAML="$cfg" \
    > /tmp/make-up.log 2>&1 || true
  cd - >/dev/null
}


step_then_容器_Up() {
  docker inspect gateway --format '{{.State.Running}}' 2>/dev/null | grep -q true \
    || fail "make up 后 gateway 容器未运行"
}


step_then_HTTPS_homepage_200() {
  docker exec gateway curl -sk https://127.0.0.1:8000/ -o /dev/null -w '%{http_code}' 2>/dev/null \
    | grep -q 200 || fail "HTTPS homepage 非 200"
}


step_then_selfcheck_报告_200() {
  docker exec gateway curl -sk https://127.0.0.1:8000/selfcheck/ 2>/dev/null \
    | grep -q 统一质检报告 || fail "/selfcheck 报告非 200/无质检内容"
}


step_given_gateway_容器_Up() {
  docker inspect gateway --format '{{.State.Running}}' 2>/dev/null | grep -q true \
    || fail "前置：gateway 容器未运行"
}


step_when_执行_make_down() {
  cd "$MAKEFILE_DIR" && make down >/dev/null 2>&1 || true
  cd - >/dev/null
}


step_then_容器移除() {
  docker inspect gateway --format '{{.State.Running}}' 2>/dev/null | grep -q true \
    && fail "make down 后容器仍在" || return 0
}
