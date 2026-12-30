#!/usr/bin/env python3
# scripts/prune-tags.py —— prune 清单计算统一实现（需求方 2026-12-30 拍板 D：三脚本分叉消除
# ——prune-list.py / prune-magpie-list.py / .github/ci/prune-dsh-list.py 归一；纯函数可离线单测）
#
# 规则（按参数组合覆盖全部现役形态）：
#   stable                  滚动 tag，永不在删除范围（由推送覆盖）
#   stable-<yyyymmdd>       --date-retain N>0 时参与：按日期降序保留最新 N 个
#                           （0=本件无日期 tag 语义——devbox-dsh 形态）
#   <anchor-prefix><值>     --anchor-prefix 非空时参与：按值排序保留最新 anchor_retain 个
#                           （stable-magpie-v<semver> 语义版本排序 / stable-dsh-<ver> 任意值排序）
# 其余 tag（管理外）不动。
# 用法：
#   prune-tags.py --tags <逗号分隔或文件> [--date-retain 3] [--anchor-prefix stable-magpie-]
#                 [--anchor-retain 1] [--mode keep|delete|all]
# 供 prune.yml workflow_call 调用（GITHUB_TOKEN packages delete 按名过滤——清理红线：
# 禁无过滤全量删，AGENTS 硬约束 2）。
import argparse
import re
import sys

DATE_RE = re.compile(r"^stable-(\d{8})$")


def ver_key(v: str):
    """锚点值排序键：纯语义版本→元组；非语义版本→(0, 原值) 兜底（稳定次序）"""
    m = re.match(r"^v?(\d+)\.(\d+)\.(\d+)$", v)
    return (1, int(m.group(1)), int(m.group(2)), int(m.group(3))) if m else (0, 0, 0, v)


def prune_tags(tags, date_retain=3, anchor_prefix="", anchor_retain=1):
    keep = set()
    managed = []
    dated = []
    anchors = []
    for t in tags:
        t = (t or "").strip()
        m = DATE_RE.match(t)
        if m and date_retain > 0:
            dated.append((m.group(1), t))
            continue
        if anchor_prefix and t.startswith(anchor_prefix):
            anchors.append((ver_key(t[len(anchor_prefix):]), t))
            continue
    dated.sort(reverse=True)
    anchors.sort(reverse=True)
    keep |= {t for _, t in dated[: max(date_retain, 0)]}
    keep |= {t for _, t in anchors[: max(anchor_retain, 0)]}
    managed = [t for _, t in dated] + [t for _, t in anchors]
    delete = [t for t in managed if t not in keep]
    return sorted(keep), delete


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--tags", default="", help="逗号分隔的 tag 列表")
    ap.add_argument("--tags-file", default="", help="每行一个 tag 的文件")
    ap.add_argument("--date-retain", type=int, default=3,
                    help="stable-<yyyymmdd> 保留数（0=本件无日期 tag 语义）")
    ap.add_argument("--anchor-prefix", default="",
                    help="锚点 tag 前缀（如 stable-magpie- / stable-dsh-；空=无锚点规则）")
    ap.add_argument("--anchor-retain", type=int, default=1,
                    help="锚点 tag 保留最新数")
    ap.add_argument("--mode", choices=["keep", "delete", "all"], default="delete")
    args = ap.parse_args()

    tags = [t for t in args.tags.split(",") if t.strip()]
    if args.tags_file:
        with open(args.tags_file, encoding="utf-8") as fh:
            tags += [ln.strip() for ln in fh if ln.strip()]
    keep, delete = prune_tags(tags, args.date_retain, args.anchor_prefix, args.anchor_retain)
    out = keep if args.mode == "keep" else (keep + delete if args.mode == "all" else delete)
    print("\n".join(out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
