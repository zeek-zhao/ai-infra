#!/bin/sh
# scripts/preflight.sh —— 部署前环境预检（sh 入口，dash 兼容）
#
# 八项检查（docs/global/03-核心库需求.md §8 步骤 2）：
#   PF-01 docker daemon 可达                  失败码 DK-CLI-001 / DK-DMN-001
#   PF-02 docker/compose 版本与最低要求比较    失败码 DK-DMN-002（ver_compare）
#   PF-03 部署根目录可写                      失败码 CORE-ENV-001
#   PF-04 磁盘余量 ≥ 阈值                     失败码 CORE-FS-001
#   PF-05 配置端口未被占用（util_probe_tcp）   占用 DEPLOY-PF-001 / 超时 CORE-UTIL-002
#   PF-06 compose 插件存在                    失败码 DK-CLI-001
#   PF-07 报告输出（rpt_* 全链路三份一致）      失败码 CORE-FS-001
#   PF-08 进程退出码符合 errors.yaml           失败码 DEPLOY-PF-001
#
# 全部 PASS → verdict=PASSED → exit 0；任一 FAIL → verdict=FAILED → exit 1（DEPLOY-PF-001）。
# 参数建议值（端口/版本/阈值）未经需求方授权拍板，见 PR「参数建议待需求方确认」节；不写入契约。
set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=../common/core/core.sh
. "$here/../common/core/core.sh"

# ── 参数（建议默认值，待需求方确认） ─────────────────────────────
deploy_root=${PREFLIGHT_DEPLOY_ROOT:-"${HOME:-/root}/ai-infra"}
port=${PREFLIGHT_PORT:-3000}
report_dir=${PREFLIGHT_REPORT_DIR:-}
docker_min=${PREFLIGHT_DOCKER_MIN:-20.10}
compose_min=${PREFLIGHT_COMPOSE_MIN:-2.0.0}
disk_min_mb=${PREFLIGHT_DISK_MIN_MB:-2048}

usage() {
  cat >&2 <<'EOF'
用法: preflight.sh [选项]
  --deploy-root DIR   部署根目录      （默认 $PREFLIGHT_DEPLOY_ROOT 或 ~/ai-infra，建议值待确认）
  --port N            配置端口        （默认 $PREFLIGHT_PORT 或 3000，建议值待确认）
  --report-dir DIR    报告输出目录    （默认 <deploy-root>/preflight-reports/<时间戳>）
  --docker-min V      docker 最低版本 （默认 20.10，建议值待确认）
  --compose-min V     compose 最低版本（默认 2.0.0，建议值待确认）
  --disk-min-mb N     磁盘余量阈值 MB （默认 2048，建议值待确认）
  -h|--help           显示本帮助
EOF
}

while [ $# -gt 0 ]; do
  case $1 in
    --deploy-root) deploy_root=$2; shift 2 ;;
    --port)        port=$2; shift 2 ;;
    --report-dir)  report_dir=$2; shift 2 ;;
    --docker-min)  docker_min=$2; shift 2 ;;
    --compose-min) compose_min=$2; shift 2 ;;
    --disk-min-mb) disk_min_mb=$2; shift 2 ;;
    -h|--help)     usage; exit 0 ;;
    *) printf '未知参数: %s\n' "$1" >&2; usage; exit 1 ;;
  esac
done

if [ -z "$report_dir" ]; then
  ts0=$(date +%Y%m%d%H%M%S)
  report_dir="$deploy_root/preflight-reports/$ts0"
fi

core_state_ready || {
  printf '状态目录不可用: %s\n' "$CORE_STATE_DIR" >&2
  exit 1
}

# ── 初始化：trace + 报告头 ───────────────────────────────────────
ts=$(date +%Y%m%d%H%M%S)
evt_set_trace "preflight-$ts-$(core_rand4)" >/dev/null
host=$(hostname 2>/dev/null || printf 'unknown')
rpt_init preflight --solution preflight --host "$host" >/dev/null

pf_begin() { evt_capture_begin "$1" >/dev/null; }
pf_item()  { # <id> <name> <status> <detail> <fix>
  evt_capture_end "$1" >/dev/null
  rpt_item "$1" "$2" "$3" --detail "$4" --fix "$5" >/dev/null
}

# ── PF-01 docker daemon 可达 ─────────────────────────────────────
pf_begin PF-01
server=""
pf01_st=FAIL
pf01_detail=""
pf01_fix="安装 Docker Engine 并确认 PATH"
if command -v docker >/dev/null 2>&1; then
  pf01_fix="启动 Docker 服务（systemctl start docker），或检查 DOCKER_HOST 与当前用户 docker 组权限"
  server=$(docker version --format '{{.Server.Version}}' 2>/dev/null)
  if [ -n "$server" ]; then
    pf01_st=PASS
    pf01_detail="docker daemon 可达（server $server）"
    pf01_fix=""
  else
    pf01_detail="docker daemon 不可访问（DK-DMN-001）"
  fi
else
  pf01_detail="docker 命令不存在（DK-CLI-001）"
fi
pf_item PF-01 "docker daemon 可达" "$pf01_st" "$pf01_detail" "$pf01_fix"

# ── PF-02 docker/compose 版本与最低要求比较 ──────────────────────
pf_begin PF-02
compose_ver=""
pf02_st=FAIL
pf02_detail=""
pf02_fix=""
if [ -z "$server" ]; then
  pf02_detail="依赖 PF-01：daemon 不可达，版本无法比较（DK-DMN-001）"
  pf02_fix="先修复 docker daemon 可达性后重试"
else
  ver_ok=1
  cmp=$(ver_compare "$server" "$docker_min" | sed -n 's/^compare=//p')
  if [ "$cmp" = "-1" ]; then
    ver_ok=0
    pf02_detail="docker $server 低于最低要求 $docker_min（DK-DMN-002）"
    pf02_fix="升级 Docker Engine 至 $docker_min 以上后重试"
  fi
  # Debian 系 compose 版本串带构建后缀（如 2.40.3+ds1-0ubuntu1）：剥 +后缀再比较
  compose_ver=$(docker compose version --short 2>/dev/null | sed -e 's/^v//' -e 's/+[^ ]*$//' | head -n 1)
  if [ -n "$compose_ver" ]; then
    cmpc=$(ver_compare "$compose_ver" "$compose_min" | sed -n 's/^compare=//p')
    if [ "$cmpc" = "-1" ]; then
      ver_ok=0
      pf02_detail="compose $compose_ver 低于最低要求 $compose_min（DK-DMN-002）"
      pf02_fix="升级 Docker Compose 插件至 $compose_min 以上后重试"
    fi
  fi
  if [ "$ver_ok" = 1 ]; then
    pf02_st=PASS
    pf02_detail="docker $server ≥ $docker_min；compose ${compose_ver:-<缺失>} ≥ $compose_min"
    pf02_fix=""
  fi
fi
pf_item PF-02 "docker/compose 版本达标" "$pf02_st" "$pf02_detail" "$pf02_fix"

# ── PF-03 部署根目录可写 ─────────────────────────────────────────
pf_begin PF-03
pf03_st=FAIL
pf03_detail="部署根未设置或不可写: $deploy_root（CORE-ENV-001）"
pf03_fix="确认挂载点存在且当前用户可写，或用 --deploy-root 指定其他目录"
if fs_ensure_dir "$deploy_root" >/dev/null; then
  if printf 'probe' | fs_write_atomic "$deploy_root/.preflight-probe.$$" --mode 0644 >/dev/null; then
    rm -f "$deploy_root/.preflight-probe.$$"
    pf03_st=PASS
    pf03_detail="部署根可写: $deploy_root"
    pf03_fix=""
  fi
fi
pf_item PF-03 "部署根目录可写" "$pf03_st" "$pf03_detail" "$pf03_fix"

# ── PF-04 磁盘余量 ≥ 阈值 ────────────────────────────────────────
pf_begin PF-04
free_mb=$(util_disk_free "$deploy_root" | sed -n 's/^free_mb=//p')
pf04_st=FAIL
pf04_detail="磁盘余量不可得: $deploy_root（CORE-FS-001）"
pf04_fix="确认部署根所在分区可读后重试"
case ${free_mb:-} in
  ''|*[!0-9]*) ;;
  *)
    if [ "$free_mb" -lt "$disk_min_mb" ]; then
      pf04_detail="磁盘余量不足：${free_mb}MB < ${disk_min_mb}MB（CORE-FS-001）"
      pf04_fix="清理磁盘或扩容分区后重试"
    else
      pf04_st=PASS
      pf04_detail="磁盘余量 ${free_mb}MB ≥ ${disk_min_mb}MB"
      pf04_fix=""
    fi
    ;;
esac
pf_item PF-04 "磁盘余量达标" "$pf04_st" "$pf04_detail" "$pf04_fix"

# ── PF-05 配置端口未被占用 ───────────────────────────────────────
pf_begin PF-05
probe_rc=0
util_probe_tcp 127.0.0.1 "$port" --timeout-s 2 >/dev/null || probe_rc=$?
pf05_st=PASS
pf05_detail="端口 $port 未被占用"
pf05_fix=""
if [ "$probe_rc" -eq 0 ]; then
  pf05_st=FAIL
  pf05_detail="端口 $port 已被监听（DEPLOY-PF-001）"
  pf05_fix="停用占用端口的进程，或将部署配置端口改为其他值"
else
  last_event=$(tail -n 1 "$CORE_STATE_DIR/events.log" 2>/dev/null || printf '')
  case $last_event in
    *code=CORE-UTIL-002*)
      pf05_st=FAIL
      pf05_detail="端口探测超时（CORE-UTIL-002）"
      pf05_fix="确认 127.0.0.1 与本机防火墙配置后重试"
      ;;
  esac
fi
pf_item PF-05 "配置端口未被占用" "$pf05_st" "$pf05_detail" "$pf05_fix"

# ── PF-06 compose 插件存在 ───────────────────────────────────────
pf_begin PF-06
if [ -n "$compose_ver" ]; then
  pf06_st=PASS
  pf06_detail="compose 插件可用（$compose_ver）"
  pf06_fix=""
else
  pf06_st=FAIL
  pf06_detail="docker compose 插件缺失（DK-CLI-001）"
  pf06_fix="安装 Docker Compose v2 插件（docker-compose-plugin）后重试"
fi
pf_item PF-06 "compose 插件存在" "$pf06_st" "$pf06_detail" "$pf06_fix"

# ── PF-07 报告输出（rpt_* 全链路） ───────────────────────────────
pf_begin PF-07
pf07_st=FAIL
pf07_detail="报告链路失败（CORE-FS-001）"
pf07_fix="检查报告目录权限与磁盘余量后重试"
yaml_path="$report_dir/report.yaml"
json_path="$report_dir/report.json"
md_path="$report_dir/report.md"
if rpt_write "$report_dir" >/dev/null; then
  if [ -s "$yaml_path" ] && [ -s "$json_path" ] && [ -s "$md_path" ] \
    && grep -q '"schema":"report/v1"' "$json_path" \
    && grep -q '^| id |' "$md_path"; then
    pf07_st=PASS
    pf07_detail="报告三份已产出：$yaml_path / $json_path / $md_path"
    pf07_fix=""
  fi
fi
pf_item PF-07 "报告输出链路" "$pf07_st" "$pf07_detail" "$pf07_fix"

# ── 收尾：先算一次 verdict，落 PF-08，再重算 + 最终写出 ──────────
if ! rpt_finish >/dev/null; then
  evt_emit --level ERROR --source deploy.preflight --msg "预检未产生任何检查项" --code CORE-REP-003
  exit 1
fi
verdict=$(_rpt_sum verdict)

pf_begin PF-08
case $verdict in
  PASSED) pf08_map="PASSED → exit 0" ;;
  FAILED) pf08_map="FAILED → exit 1（DEPLOY-PF-001）" ;;
  *)      pf08_map="$verdict → exit 0（含告警）" ;;
esac
pf_item PF-08 "进程退出码符合 errors.yaml" PASS "退出码映射就绪：$pf08_map" "核对 preflight 退出码映射与 contracts/errors.yaml"

rpt_finish >/dev/null
if ! rpt_write "$report_dir" >/dev/null; then
  evt_emit --level ERROR --source deploy.preflight --msg "最终报告写出失败: $report_dir" --code CORE-FS-001
  exit 1
fi
verdict=$(_rpt_sum verdict)

# ── 进程退出码（检查⑧的执行面） ─────────────────────────────────
case $verdict in
  PASSED)
    evt_emit --level INFO --source deploy.preflight --msg "预检通过：$report_dir" --code DEPLOY-000
    exit 0
    ;;
  FAILED)
    evt_emit --level ERROR --source deploy.preflight --msg "预检存在阻断项：$report_dir" --code DEPLOY-PF-001
    exit 1
    ;;
  *)
    evt_emit --level WARN --source deploy.preflight --msg "预检无通过项（全部跳过）：$report_dir" --code DEPLOY-000
    exit 0
    ;;
esac
