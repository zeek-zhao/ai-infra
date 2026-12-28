#!/bin/sh
# solutions/mcp-gw/deploy/yaml-vars.sh —— mcp-gw.yaml → shell 变量（唯一解析实现）
# 形态沿 devbox-ssh deploy/yaml-vars.sh 模式（eval 安全单引号输出）；官方 env 键名
# 扁平直读零翻译（需求方 2026-12-28 拍板：gw-yaml-to-vars.py 跨方案引用移除，
# 完全自包含）。Makefile 与 bats 共用本脚本，消双处解析漂移。
#
# 用法: yaml-vars.sh <mcp-gw.yaml>
# 输出: KEY=value 行（值经单引号转义，eval 安全）；注释行/未知键跳过；缺省由 Makefile 兜底
set -eu
[ $# -ge 1 ] || { echo "usage: yaml-vars.sh <mcp-gw.yaml>" >&2; exit 2; }
[ -f "$1" ] || { echo "mcp-gw.yaml 不存在: $1（make config 从 sample 生成后填写）" >&2; exit 2; }
# 旧形态检测（需求方 2026-12-28 拍板：消静默忽略坑）——检测到 services: 嵌套形态
# （round-11 前旧键名）→ 明确报错引导迁移至扁平官方键名（sample 为准）
if grep -qE '^services:[[:space:]]*$' "$1"; then
  echo "ERROR: 检测到旧 services.* 嵌套形态——本解析器仅支持扁平官方 env 键名形态。" >&2
  echo "  请迁移: 以 mcp-gw.sample.yaml 为准（顶层官方键 GITHUB_PERSONAL_ACCESS_TOKEN/" >&2
  echo "  JENKINS_URL/JENKINS_USER/JENKINS_API_TOKEN/GERRIT_URL/GERRIT_AUTH_TOKEN/" >&2
  echo "  GERRIT_USERNAME/CONFLUENCE_URL/CONFLUENCE_PERSONAL_TOKEN/JIRA_URL/" >&2
  echo "  JIRA_PERSONAL_TOKEN），值从旧文件对应项平移；迁移后重跑 make up。" >&2
  exit 2
fi

awk -v Q="'" '
  /^[A-Za-z][A-Za-z0-9_]*:/ {
    key = toupper($1)
    sub(/:$/, "", key)
    val = substr($0, length($1) + 2)
    sub(/^[ \t]+/, "", val)
    sub(/[ \t]+$/, "", val)
    sub(/^"/, "", val)
    sub(/"$/, "", val)
    gsub(Q, Q "\\" Q, val)
    if (val != "" && val != "[]") {
      # YAML 列表形态归一：["8888:8888","9999:9999"] → "8888:8888 9999:9999"（空格分隔对）
      gsub(/^\[/, "", val)
      gsub(/\]$/, "", val)
      gsub(/"/, "", val)
      gsub(/,/, " ", val)
      gsub(/[ \t]+/, " ", val)
      sub(/[ \t]+$/, "", val)
      printf "%s=%s%s%s\n", key, Q, val, Q
    }
  }
' "$1"
