#!/usr/bin/env python3
"""network-report.py —— 第一阶段状态表终端渲染（宿主侧读 network-status.json）。"""
import json
import sys

path = sys.argv[1] if len(sys.argv) > 1 else ""
try:
    table = json.load(open(path, encoding="utf-8"))
except Exception as exc:
    print(f"  （状态表读取失败: {exc}——网络容器日志为准）")
    sys.exit(0)
for e in table:
    mark = "✓" if e.get("status") == "成功" else "⏭"
    print(f"  {mark} {e.get('gate')}: {e.get('url') or '—'}  [{e.get('status')}]")
    if e.get("reason"):
        print(f"      原因: {e['reason']}")
    if e.get("hint"):
        print(f"      下一步: {e['hint']}")
ok_n = sum(1 for e in table if e.get("status") == "成功")
print(f"汇总: {ok_n}/{len(table)} 网段就绪（Stage1 恒退出码 0）")
