#!/usr/bin/env python3
# scripts/mirror-sync-run.py —— mirror 同步主逻辑（阶段 E；需求 v2.0.0 D1/D10/W2/W8）
#
# 真源：config/image-registry.yaml mirrors.items（18 件）。
# 行为：逐件 crane digest <source> → 与登记现 digest 比对 →
#   一致：SKIP（幂等记录）；
#   不一致：crane copy → ghcr …/ai-infra/mirror.<名>:{stable,stable-<当日>} → 回写登记表 digest。
# 失败件不阻断（逐件 try，汇总表输出；退出码=失败件数>0 时 1——由 workflow 汇总承载）。
# CI-only（D23）：本脚本设计为 GitHub Actions 内运行（ghcr 推送经 GITHUB_TOKEN）；
# 本地运行仅限 --dry-run（不 copy 不回写，只列计划）。
#
# 用法：mirror-sync-run.py [--registry <path>] [--filter <short名>] [--dry-run]
import argparse
import json
import time
import os
import re
import subprocess
import sys

try:
    import yaml
except ImportError:
    print("缺少 PyYAML（python3-yaml）", file=sys.stderr)
    sys.exit(1)

SRC = "mirror-sync"


def sh(args, capture=True):
    return subprocess.run(args, capture_output=capture, text=True)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--registry", default="config/image-registry.yaml")
    ap.add_argument("--filter", default="")
    ap.add_argument("--dest-owner", default="")
    ap.add_argument("--date", default="")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    doc = yaml.safe_load(open(args.registry, encoding="utf-8"))
    owner = args.dest_owner or "owner"
    date = args.date or "dryrun"
    dest = f"ghcr.io/{owner}/ai-infra"
    base_digest = doc["bases"]["magpie-upstream"]["digest"]

    reg_text = open(args.registry, encoding="utf-8").read()
    results = []
    failures = 0
    for it in doc["mirrors"]["items"]:
        short = it["name"].replace("mirror.", "")
        if args.filter and short != args.filter:
            continue
        src = it["source"].replace("<滚动digest>", base_digest)
        up = sh(["crane", "digest", src]).stdout.strip()
        if not up.startswith("sha256:"):
            results.append({"name": short, "status": "FAIL", "detail": "digest-unavailable"})
            print(f"DIGEST {short} FAIL digest-unavailable")
            failures += 1
            continue
        m = re.search(r"name: " + re.escape(it["name"]) + r",\s*source: ([^,}]*)", reg_text)
        registered = ""
        if m and "@sha256:" in m.group(1):
            registered = "sha256:" + m.group(1).rsplit("@sha256:", 1)[-1]
        if registered == up:
            results.append({"name": short, "status": "SKIP", "digest": up})
            print(f"DIGEST {short} SKIP digest={up}")
            continue
        results.append({"name": short, "status": "SYNC", "digest": up})
        print(f"DIGEST {short} SYNC digest={up}")
        if args.dry_run:
            print(f"PLAN {short} → {dest}/mirror.{short}:stable + :stable-{date}")
            continue
        for tag in ("stable", f"stable-{date}"):
            copy_cmd = ["crane", "copy", src, f"{dest}/mirror.{short}:{tag}"]
            r = sh(copy_cmd)
            if r.returncode != 0:
                # retry ×2（caddy/mysql 等大件 copy 间歇失败——批 2 遗留项）
                for attempt in range(2):
                    time.sleep(5)
                    r = sh(copy_cmd)
                    if r.returncode == 0:
                        break
            if r.returncode != 0:
                print(f"SYNC {short} tag={tag} copy 失败: {r.stderr.strip()[:200]}")
                failures += 1
        # 回写登记表 digest（变更件；真源单点）
        def rewrite(text: str) -> str:
            return re.sub(
                r"(name: " + re.escape(it["name"]) + r",\s*source: \S+?)(@\S+)?([,}])",
                lambda mm: mm.group(1) + "@" + up + mm.group(3),
                text, count=1)
        reg_text = rewrite(reg_text)
        open(args.registry, "w", encoding="utf-8").write(reg_text)

    summary_path = os.environ.get("MIRROR_SUMMARY", "/tmp/mirror-results.json")
    with open(summary_path, "w", encoding="utf-8") as fh:
        json.dump(results, fh, ensure_ascii=False, indent=1)
    print(f"SUMMARY total={len(results)} fail={failures}")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
