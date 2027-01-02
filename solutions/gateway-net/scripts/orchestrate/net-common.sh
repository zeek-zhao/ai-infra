#!/bin/bash
# net-common —— 双实例参数解析+公共动作库（net-up/net-reload source 用——O2 消重）
# 依赖：调用方先置 SOL；提供 net_common_resolve/require_env/prep_report 三个函数。

net_common_resolve() { # $1=INST → 置 PROJECT/CT/ENV_F/FILES
  case "$1" in
    shared) PROJECT=gateway-net;      CT=gateway-net;      ENV_F="$SOL/compose/.env";      FILES=(-f "$SOL/compose/docker-compose.yml");;
    host)   PROJECT=gateway-net-host; CT=gateway-net-host; ENV_F="$SOL/compose/.env.host"; FILES=(-f "$SOL/compose/docker-compose.yml" -f "$SOL/compose/compose.host.yml" -f "$SOL/compose/compose.host-override.yml");;
    *) echo "net-common: 未知实例形态 $1（shared|host）"; return 1;;
  esac
}

net_common_require_env() {
  [ -f "$ENV_F" ] || { echo "net-common: $ENV_F 未渲染——先 make env / make env-host"; return 1; }
  grep -qE '^EASYTIER_CONFIG_FILE=.+' "$ENV_F" || { echo "net-common: EASYTIER_CONFIG_FILE 空——零空挂载拦截"; return 1; }
}

net_common_prep_report() {
  echo "[$INST] 容器内两门核备（逐门如实——恒 exit 0）"
  docker exec "$CT" python3 /opt/ai-infra/scripts/prep/network-prep.py
  docker exec "$CT" python3 /opt/ai-infra/scripts/prep/network-report.py /data/reports/network-status.json
}
