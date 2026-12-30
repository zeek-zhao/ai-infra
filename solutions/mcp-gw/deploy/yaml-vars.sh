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
# 旧形态拦截职责已由 render-stack 平铺兼容形态承担（round-39 移除误伤守卫——现行多用户矩阵形态=合法输入）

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
