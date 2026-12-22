#!/usr/bin/env python3
# scripts/prune-list.py —— prune 删除清单计算（D3 retain-3；纯函数可离线单测）
#
# 输入：某包某通道的 tag 列表（如 ghcr …/ai-infra/<名>:stable-<yyyymmdd> 全量）；
# 输出：应删除清单——按日期降序保留最新 retain 个，其余删除；stable 滚动 tag 不在
#       删除范围（由推送覆盖）。
# 用法：prune-list.py --tags <逗号分隔或文件> [--retain 3]
#       供 prune.yml workflow_call 调用（GITHUB_TOKEN packages delete 按 name/tag 过
#       滤——清理红线：禁无过滤全量删，AGENTS 硬约束 2）。
import argparse
import re
import sys

TAG_RE = re.compile(r"^stable-(\d{8})$")


def prune_list(tags, retain=3):
    """返回 (保留, 删除) 两个列表；tags 为 stable-<yyyymmdd> 集合（顺序无关）。

    纯函数：非法/重复条目忽略；retain<0 按 0 处理。
    """
    dated = []
    for t in tags:
        t = (t or "").strip()
        m = TAG_RE.match(t)
        if m:
            dated.append((m.group(1), t))
    dated.sort(reverse=True)
    keep = [t for _, t in dated[: max(retain, 0)]]
    keep_set = set(keep)
    delete = [t for _, t in dated if t not in keep_set]
    return keep, delete


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--tags", default="", help="逗号分隔的 stable-<yyyymmdd> 列表")
    ap.add_argument("--tags-file", default="", help="每行一个 tag 的文件")
    ap.add_argument("--retain", type=int, default=3)
    ap.add_argument("--mode", choices=["keep", "delete", "all"], default="delete")
    args = ap.parse_args()

    tags = [t for t in args.tags.split(",") if t.strip()]
    if args.tags_file:
        with open(args.tags_file, encoding="utf-8") as fh:
            tags += [ln.strip() for ln in fh if ln.strip()]
    keep, delete = prune_list(tags, args.retain)
    out = keep if args.mode == "keep" else delete
    print("\n".join(out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
