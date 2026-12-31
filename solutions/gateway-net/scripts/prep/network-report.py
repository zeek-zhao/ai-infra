#!/usr/bin/env python3
"""network-report —— 状态表 JSON 终端渲染（逐门成功/未就绪+原因+下一步）。

用法: network-report.py <network-status.json>（容器内执行，net-up.sh 尾步调用）
"""
import json
import sys

path = sys.argv[1] if len(sys.argv) > 1 else ""
try:
    table = json.load(open(path, encoding="utf-8"))
except Exception as exc:
    print(f"  （状态表读取失败: {exc}——容器日志为准）")
    sys.exit(0)
for e in table:
    mark = "✓" if e.get("status") == "成功" else "⏳"
    print(f"  {mark} {e.get('gate')}: {e.get('url') or '—'}  [{e.get('status')}]")
    if e.get("reason"):
        print(f"      原因: {e['reason']}")
    if e.get("hint"):
        print(f"      下一步: {e['hint']}")
