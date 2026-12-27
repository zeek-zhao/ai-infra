#!/usr/bin/env python3
# .github/ci/prune-dsh-list.py —— devbox-dsh tag 特例清理清单（需求方 2026-12-27 批准）
#
# 语义：devbox-dsh 无 stable-<yyyymmdd> 日期 tag；stable-dsh-<dsh版本> 仅保留最新
# 1 个，被新版取代的旧版删（与 stable 滚动两 tag 语义一致）。版本序纯函数可离线单测：
# final(2) > 预发布(1)（semver 语义 0.3.0 > 0.3.0-rc.9）；预发布内 alpha<beta<rc
# 字典序、序号数值比较；非法 tag 排最后（永不保留）。stable 滚动 tag 不在删除范围
# （由推送覆盖）。
# 用法：prune-dsh-list.py --tags <逗号分隔> | --tags-file <文件> [--keep 1]
#       [--mode keep|delete|all]
# 供 prune.yml devbox-dsh 分支调用（GITHUB_TOKEN packages delete 按 name/tag 过滤——
# 清理红线：禁无过滤全量删，AGENTS 硬约束 2）。
import argparse
import re
import sys

TAG_RE = re.compile(r"^stable-dsh-(\d+)\.(\d+)\.(\d+)(?:-([a-z]+)\.?(\d+))?$")


def version_key(tag):
    """版本排序键：非法 tag → (0,) 排最后；final(2) > 预发布(1)；预发布内 alpha<beta<rc。"""
    m = TAG_RE.match(tag)
    if not m:
        return (0,)
    a, b, c, pre, num = m.groups()
    if pre is None:
        return (1, int(a), int(b), int(c), 2, "", 0)
    return (1, int(a), int(b), int(c), 1, pre, int(num or 0))


def prune_dsh_list(tags, keep=1):
    """返回 (保留, 删除) 两个列表；tags 为 stable-dsh-<dsh版本> 集合（顺序无关）。

    纯函数：非法条目忽略（不删不改）；keep<0 按 0 处理。
    """
    vers = sorted((t for t in tags if version_key(t) != (0,)), key=version_key)
    keep_n = max(keep, 0)
    kept = vers[len(vers) - keep_n:] if keep_n else []
    kept_set = set(kept)
    delete = [t for t in vers if t not in kept_set]
    return kept, delete


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--tags", default="", help="逗号分隔的 stable-dsh-<版本> 列表")
    ap.add_argument("--tags-file", default="", help="每行一个 tag 的文件")
    ap.add_argument("--keep", type=int, default=1, help="保留最新 N 个（默认 1）")
    ap.add_argument("--mode", choices=["keep", "delete", "all"], default="delete")
    args = ap.parse_args()

    tags = [t for t in args.tags.split(",") if t.strip()]
    if args.tags_file:
        with open(args.tags_file, encoding="utf-8") as fh:
            tags += [ln.strip() for ln in fh if ln.strip()]
    keep, delete = prune_dsh_list(tags, args.keep)
    out = keep if args.mode == "keep" else delete
    print("\n".join(out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
