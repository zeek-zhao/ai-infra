#!/usr/bin/env python3
# scripts/prune-magpie-list.py —— magpie-gw prune 清单计算（需求方 2026-12-27 三 tag 方案；
# prune-list.py 同款形态推广）。纯函数可离线单测。
#
# 规则：
#   stable               滚动 tag，不在删除范围（由推送覆盖）
#   stable-<yyyymmdd>    按日期降序保留最新 date_retain（默认 3）个，其余删除
#   stable-magpie-<版本> 组件锚点（官方 magpie 版本）按语义版本降序保留最新 comp_retain
#                        （默认 1）个，其余删除
# 用法：prune-magpie-list.py --tags <逗号分隔或文件> [--date-retain 3] [--comp-retain 1]
#       [--mode keep|delete|all]；供 prune.yml workflow_call 调用（GITHUB_TOKEN packages
#       delete 按 name/tag 过滤——清理红线：禁无过滤全量删，AGENTS 硬约束 2）。
import argparse
import re
import sys

DATE_RE = re.compile(r"^stable-(\d{8})$")
VER_RE = re.compile(r"^stable-magpie-(v?\d+\.\d+\.\d+)$")


def ver_key(v: str):
    return tuple(int(x) for x in v.lstrip("v").split("."))


def prune_magpie(tags, date_retain=3, comp_retain=1):
    """返回 (保留, 删除) 两个列表；非法/重复条目忽略；retain<0 按 0 处理。"""
    dated = []
    vers = []
    for t in tags:
        t = (t or "").strip()
        m = DATE_RE.match(t)
        if m:
            dated.append((m.group(1), t))
            continue
        m = VER_RE.match(t)
        if m:
            vers.append((ver_key(m.group(1)), t))
    dated.sort(reverse=True)
    vers.sort(reverse=True)
    keep = set()
    keep |= {t for _, t in dated[: max(date_retain, 0)]}
    keep |= {t for _, t in vers[: max(comp_retain, 0)]}
    managed = [t for _, t in dated] + [t for _, t in vers]
    delete = [t for t in managed if t not in keep]
    return sorted(keep), delete


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--tags", default="", help="逗号分隔的 magpie-gw tag 列表")
    ap.add_argument("--tags-file", default="", help="每行一个 tag 的文件")
    ap.add_argument("--date-retain", type=int, default=3)
    ap.add_argument("--comp-retain", type=int, default=1)
    ap.add_argument("--mode", choices=["keep", "delete", "all"], default="delete")
    args = ap.parse_args()

    tags = [t for t in args.tags.split(",") if t.strip()]
    if args.tags_file:
        with open(args.tags_file, encoding="utf-8") as fh:
            tags += [ln.strip() for ln in fh if ln.strip()]
    keep, delete = prune_magpie(tags, args.date_retain, args.comp_retain)
    out = keep if args.mode == "keep" else (keep + delete if args.mode == "all" else delete)
    print("\n".join(out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
