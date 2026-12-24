# common/render/render.sh —— 模板渲染（功能层，shell 权威单实现）
#
# 契约：contracts/render.yaml（render@1.0.0，待需求方确认）；错误码 ⊆ errors.yaml
# （RND-001 渲染变量缺失＝提案新码；CORE-FS-001 输入文件不存在）。
# 复用 common/core 设施（事件流 / core_fail / fs_write_atomic），不重复实现。
# dash 兼容；stdout 只出数据（out=<路径>）；日志与事件走 stderr。
#
# 幂等口径：同输入重复渲染输出 byte 级一致（渲染是输入的纯函数）。
# vars 文件：KEY=VALUE 行；# 注释与空行跳过；KEY 约定 [A-Za-z_][A-Za-z0-9_]*；
# 值可含空格；值中的 & 与 \ 做替换转义；模板约定：值不含 {{VAR}} 形态（不递归展开）。
# 渲染失败（缺变量等）不落盘。

# _here 兜底：source 语境（gateway.sh 已定义 _here）直接继承；$0 语境（独立
# 执行）按 $0 推导——消 render.sh 独立 source 时 core.sh 路径漂移
_here="${_here:-$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)}"
# shellcheck source=../core/core.sh
. "$_here/../core/core.sh"

rnd_render() { # <template_path> <vars_file> <out_path>
  local tpl="${1:-}" varsf="${2:-}" out="${3:-}"
  if [ -z "$tpl" ] || [ -z "$varsf" ] || [ -z "$out" ] || [ ! -f "$tpl" ] || [ ! -f "$varsf" ]; then
    core_fail CORE-FS-001 "模板或变量文件不存在（tpl=$tpl vars=$varsf）"
    return $?
  fi
  local tmp="$CORE_STATE_DIR/render.$$.out" errf="$CORE_STATE_DIR/render.$$.err" rc
  # awk 两遍读：第一遍 vars（KEY=VALUE），第二遍模板替换并收集缺失变量
  awk '
    FNR == NR {
      line = $0
      sub(/\r$/, "", line)
      if (line == "" || line ~ /^#/) next
      eq = index(line, "=")
      if (eq > 1) {
        key = substr(line, 1, eq - 1)
        val = substr(line, eq + 1)
        gsub(/[&\\]/, "\\\\&", val)
        map[key] = val
      }
      next
    }
    {
      line = $0
      for (k in map) gsub("\\{\\{" k "\\}\\}", map[k], line)
      t = line
      while (match(t, /\{\{[A-Za-z_][A-Za-z0-9_]*\}\}/)) {
        name = substr(t, RSTART + 2, RLENGTH - 4)
        if (index(missing, name) == 0) missing = missing " " name
        t = substr(t, RSTART + RLENGTH)
      }
      print line
    }
    END {
      if (missing != "") {
        print missing > "/dev/stderr"
        exit 2
      }
    }
  ' "$varsf" "$tpl" > "$tmp" 2>"$errf"
  rc=$?
  if [ "$rc" -eq 2 ]; then
    core_fail RND-001 "渲染变量缺失:$(tr -s ' ' < "$errf")"
    rc=$?   # 先捕获统一出口退码，再清理（rm 会重置 $?）
    rm -f "$tmp" "$errf"
    return "$rc"
  fi
  if [ "$rc" -ne 0 ]; then
    core_fail CORE-FS-001 "渲染处理失败（awk rc=$rc）"
    rc=$?
    rm -f "$tmp" "$errf"
    return "$rc"
  fi
  rm -f "$errf"
  fs_write_atomic "$out" --mode 0644 < "$tmp" >/dev/null
  rc=$?
  if [ "$rc" -ne 0 ]; then
    rm -f "$tmp"
    return "$rc"   # fs 失败码（CORE-FS-00x）原样上抛
  fi
  rm -f "$tmp"
  core_emit_event INFO core.render - "渲染完成: $out"
  printf 'out=%s\n' "$out"
  return 0
}
