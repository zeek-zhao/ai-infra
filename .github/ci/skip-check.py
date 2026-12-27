#!/usr/bin/env python3
# .github/ci/skip-check.py —— D4 不重编：输入变更检测（层/镜像名参数）
#
# skip 语义（M2 修正：基线=registry manifest digest 比对，弃工作树基线文件）：
#   本层构建输入未变（input_hash == INPUT_HASH_BASELINE，基线经 actions/cache 跨 run
#   持久化）且 本层 registry stable manifest digest 在位（=本层已推送同步）→ skipped=true。
#   上游 digest 变化 → input_hash 变 → 必然重建（D4 传递语义）。
#   PR 语境（只测不推 D23）：上游未推送 digest 为空 → 本层跳过（上游镜像在
#   Actions 独立 runner 不可引用）；main push 语境 digest 全链传递（G 阶段验证）。
#   devbox-dsh 特例（需求方 2026-12-27 批准）：hash 额外编入 sample dsh.version 值——
#   dsh 版本变动→重建（tag=stable-dsh-<新版本>，无日期 tag；ARG 为构建权威源）。
# env：
#   UPSTREAM_DIGEST        上游 job 输出 digest（needs 传递）
#   INPUT_HASH_BASELINE    上次 run 的 input_hash（actions/cache 恢复）
#   REGISTRY_STABLE_DIGEST 本层 ghcr stable 当前 manifest digest（workflow crane digest 步传入）
#   GITHUB_OUTPUT
import hashlib
import os
import re
import sys

name = sys.argv[1] if len(sys.argv) > 1 else ""
here = os.path.dirname(os.path.abspath(__file__))
repo_root = os.path.dirname(os.path.dirname(here))  # .github/ci/ → 仓根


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
                # 内容 hash（收敛轮 2 复核修正：仅编入文件相对路径+内容——消纯 rename
                # 误漏检；路径变更但内容不变 → hash 稳定，跳过判定不受 rename 干扰）
                rel = os.path.relpath(p, ctx)
                h.update(rel.encode())
                h.update(open(p, "rb").read())
    # devbox-dsh 特例（需求方 2026-12-27 批准）：sample devbox-dsh.sample.yaml 的
    # dsh.version 值编入 hash——版本变动→重建。仅取 version 值（非整文件），
    # sample 其余编辑（注释/端口等）不触发重建；ARG 已随 Dockerfile 在位。
    if name == "devbox-dsh":
        sample = os.path.join(repo_root, "solutions", "devbox-dsh", "devbox-dsh.sample.yaml")
        dsh_ver = "<none>"
        if os.path.isfile(sample):
            m = re.search(r'^\s+version:\s*"?([0-9A-Za-z.\-]+)"?\s*$',
                          open(sample, encoding="utf-8").read(), re.M)
            if m:
                dsh_ver = m.group(1)
        h.update(f"dsh-version:{dsh_ver}".encode())
    return h.hexdigest()


cur = input_hash()
baseline = os.environ.get("INPUT_HASH_BASELINE", "").strip()
reg_digest = os.environ.get("REGISTRY_STABLE_DIGEST", "").strip()
up = os.environ.get("UPSTREAM_DIGEST", "").strip()

input_unchanged = bool(baseline) and baseline == cur
registry_in_sync = reg_digest.startswith("sha256:")

pr_context = os.environ.get("GITHUB_EVENT_NAME") == "pull_request"
if pr_context and not up.endswith("sha256:") and not re.search(r"sha256:[0-9a-f]{64}$", up):
    # PR 语境 upstream-ref 未携带 fresh digest（@ 尾空）→ 上游未推送 → 本层跳过
    skipped = True
else:
    skipped = input_unchanged and registry_in_sync

out = os.environ.get("GITHUB_OUTPUT")
if out:
    with open(out, "a", encoding="utf-8") as fh:
        fh.write(f"skipped={'true' if skipped else 'false'}\n")
        fh.write(f"input_hash={cur}\n")
print(f"skip-check {name}: skipped={skipped} input_unchanged={input_unchanged} "
      f"registry={'set' if reg_digest else 'none'} upstream={'set' if up else 'none'} pr={pr_context}")
