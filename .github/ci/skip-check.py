#!/usr/bin/env python3
# .github/ci/skip-check.py —— D4 不重编：输入变更检测（层/镜像名参数）
# 逻辑：hash(Dockerfile.<名> + docker/<名>/**) + 上游 digest → 与基线 artifact
# （上一次成功 run 的 digest-summary.json）比对 → 一致 skipped=true；无基线（首跑）= false。
# 用法：skip-check.py <名>（env: UPSTREAM_DIGEST 上游 digest；GITHUB_OUTPUT）
import hashlib
import os
import sys

name = sys.argv[1] if len(sys.argv) > 1 else ""
repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
repo_root = os.path.dirname(repo_root)  # .github/ci/ → 仓根


def input_hash() -> str:
    h = hashlib.sha256()
    df = os.path.join(repo_root, "docker", f"Dockerfile.{name}")
    if os.path.isfile(df):
        h.update(open(df, "rb").read())
    ctx = os.path.join(repo_root, "docker", name)
    if os.path.isdir(ctx):
        for root, dirs, files in os.walk(ctx):
            dirs.sort()
            for fn in sorted(files):
                p = os.path.join(root, fn)
                h.update(p.encode())
                h.update(open(p, "rb").read())
    return h.hexdigest()


up = os.environ.get("UPSTREAM_DIGEST", "").strip()
cur = f"{input_hash()}|{up}"

# 基线：.github/ci/baseline/<名>.txt（由 build-step.py --push 成功后写回并 artifact 化）
baseline_p = os.path.join(repo_root, ".github", "ci", "baseline", f"{name}.txt")
baseline = ""
if os.path.isfile(baseline_p):
    baseline = open(baseline_p, encoding="utf-8").read().strip()

skipped = bool(baseline) and baseline == cur
# PR 语境（只测不推 D23）：上游未推送 digest 为空 → 本层跳过（上游镜像在 Actions
# 独立 runner 不可引用）；main push 语境 digest 全链传递（G 阶段验证）
if not up and os.environ.get("GITHUB_EVENT_NAME") == "pull_request":
    skipped = True
out = os.environ.get("GITHUB_OUTPUT")
if out:
    with open(out, "a", encoding="utf-8") as fh:
        fh.write(f"skipped={'true' if skipped else 'false'}\n")
        fh.write(f"input_hash={cur}\n")
print(f"skip-check {name}: skipped={skipped} cur={cur[:32]}… baseline={'set' if baseline else 'none'}")
