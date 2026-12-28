#!/usr/bin/env python3
# .github/ci/build-step.py —— CI 构建步骤封装（build/smoke/push/digest 输出）
#
# 用法：build-step.py <名> [--build-base-ref <registry ref>] [--push] [--digest-out <output 名>]
# 行为（D23：仅本流水线内推送；D4：--cache-to type=ghcr <名>-cache）：
#   1. docker buildx build --load -t ai-infra/<名>:stable --build-arg BUILD_BASE_REF=<ref>
#      --cache-from/to type=registry,ref=ghcr…/ai-infra/<名>-cache:buildkit
#   2. 冒烟（镜像内版本自检已内嵌 Dockerfile RUN；此处以 docker run 兜底探活）
#   3. --push：docker push stable（stable-<当日> 同推；devbox-dsh 特例=stable-dsh-<DSH_VERSION>
#      无日期 tag——需求方 2026-12-27 批准）→ digest 写 GITHUB_OUTPUT/--digest-out
#   4. --push 成功后写 skip-check 基线（.github/ci/baseline/<名>.txt = input_hash|上游digest）
# PR 语境（GITHUB_EVENT_NAME=pull_request）跳过 push——只测不推。
import os
import re
import subprocess
import sys
import datetime

name = sys.argv[1] if len(sys.argv) > 1 else ""
args = sys.argv[2:]
build_base_ref = ""
do_push = False
digest_out = ""
i = 0
while i < len(args):
    if args[i] == "--build-base-ref":
        build_base_ref = args[i + 1]
        if build_base_ref.endswith("@"):
            # PR 语境上游不推送（digest 空）→ fallback 登记 tag 引用（ghcr 登录后可拉）
            build_base_ref = build_base_ref[:-1]
        i += 2
    elif args[i] == "--push":
        do_push = True
        i += 1
    elif args[i] == "--digest-out":
        digest_out = args[i + 1]
        i += 2
    else:
        i += 1

owner = os.environ.get("GITHUB_REPOSITORY_OWNER", "").lower() or os.environ.get("GH_OWNER", "owner")
repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
repo_root = os.path.dirname(repo_root)
registry = f"ghcr.io/{owner}/ai-infra"
image = f"{registry}/{name}:stable"
event = os.environ.get("GITHUB_EVENT_NAME", "")
is_push = do_push and event != "pull_request"
date = datetime.datetime.utcnow().strftime("%Y%m%d")


def run(cmd):
    print("+", " ".join(cmd))
    r = subprocess.run(cmd)
    if r.returncode != 0:
        sys.exit(r.returncode)


def ghcr_login_if_needed():
    """B2：ghcr 登录（cache-to/push 匿名 403 修复）——stdin 传 GITHUB_TOKEN 零回显。"""
    tok = os.environ.get("GHCR_PUSH_TOKEN", "").strip() or os.environ.get("GH_TOKEN", "").strip()
    if not tok:
        print("GHCR_PUSH_TOKEN/GH_TOKEN 未注入——跳过 ghcr 登录（匿名缓存导出将 403）")
        return
    r = subprocess.run(
        ["docker", "login", "ghcr.io", "-u", os.environ.get("GH_ACTOR", "bot"),
         "--password-stdin"],
        input=tok, capture_output=True, text=True)
    print("ghcr login:", "ok" if r.returncode == 0 else f"rc={r.returncode}")


ghcr_login_if_needed()

build_cmd = ["docker", "buildx", "build", "--load",
             "-f", f"docker/Dockerfile.{name}", "-t", image]
if build_base_ref:
    build_cmd += ["--build-arg", f"BUILD_BASE_REF={build_base_ref}"]
build_cmd += ["--cache-from", f"type=registry,ref={registry}/{name}-cache:buildkit"]
if is_push:
    build_cmd += ["--cache-to", f"type=registry,ref={registry}/{name}-cache:buildkit,mode=max"]
build_cmd += [repo_root]
run(build_cmd)

# 冒烟兜底探活（每 Dockerfile 已内嵌版本自检 RUN；此处探活镜像可运行）
run(["docker", "run", "--rm", "--entrypoint", "/bin/sh", image, "-c", "echo smoke-alive"])

digest = ""  # PR 语境（不推送）保持定义——else 输出分支引用（bugfix：#91 暴露的潜在 NameError）

def extract_dsh_version(root):
    """devbox-dsh 版本权威源：docker/Dockerfile.devbox-dsh 的 ARG DSH_VERSION（构建期单一
    事实源——stable-dsh-<该值> tag 与镜像内容一致；sample dsh.version 为部署口径注记，
    版本变动→ARG 同步改→重建）。"""
    df = os.path.join(root, "docker", "Dockerfile.devbox-dsh")
    m = re.search(r"^ARG\s+DSH_VERSION=([^\s#]+)", open(df, encoding="utf-8").read(), re.M)
    if not m:
        sys.exit("devbox-dsh 缺 ARG DSH_VERSION——stable-dsh-<版本> tag 特例无法拼装（build 中止）")
    return m.group(1).strip()


if is_push:
    run(["docker", "push", image])
    if name == "devbox-dsh":
        # devbox-dsh tag 特例（需求方 2026-12-27 批准）：stable + stable-dsh-<DSH_VERSION>，
        # 跳过 stable-<yyyymmdd>（版本/配置不变不重建；AGENTS 硬约束 9 特例注记）
        dsh_ver = extract_dsh_version(repo_root)
        versioned = f"{registry}/{name}:stable-dsh-{dsh_ver}"
        run(["docker", "tag", image, versioned])
        run(["docker", "push", versioned])
        print(f"devbox-dsh 特例 tag：stable + stable-dsh-{dsh_ver}（跳过 stable-{date}）")
    elif name == "magpie-gw":
        # magpie-gw 特例（需求方 2026-12-27 三 tag 方案）：stable + stable-<yyyymmdd> +
        # stable-magpie-<官方版本> 组件锚点——基底内 magpie 二进制版本探测（探测失败=警告
        # 不阻断，stable/stable-<date> 已在位，断裂防护不受影响）
        dated = f"{registry}/{name}:stable-{date}"
        run(["docker", "tag", image, dated])
        run(["docker", "push", dated])
        r = subprocess.run(["docker", "run", "--rm", "--entrypoint", "/magpie", image, "--version"],
                           capture_output=True, text=True)
        m = re.search(r"v?(\d+\.\d+\.\d+)", r.stdout or "")
        if m:
            anchor = f"{registry}/{name}:stable-magpie-v{m.group(1)}"
            run(["docker", "tag", image, anchor])
            run(["docker", "push", anchor])
        else:
            print(f"警告: magpie 版本探测失败，stable-magpie-* 锚点 tag 跳过: {(r.stderr or r.stdout or '').strip()[:160]}")
    else:
        dated = f"{registry}/{name}:stable-{date}"
        run(["docker", "tag", image, dated])
        run(["docker", "push", dated])
    # digest（manifest）——push 后经 imagetools 读取
    r = subprocess.run(["docker", "buildx", "imagetools", "inspect", image],
                       capture_output=True, text=True)
    for ln in r.stdout.splitlines():
        if ln.startswith("Digest:"):
            digest = ln.split("Digest:", 1)[1].strip()
    digest = digest or subprocess.run(
        ["docker", "image", "inspect", "--format", "{{index .RepoDigests 0}}", image],
        capture_output=True, text=True).stdout.strip().split("@")[-1]
    out = os.environ.get("GITHUB_OUTPUT")
    if out and digest_out:
        with open(out, "a", encoding="utf-8") as fh:
            fh.write(f"{digest_out}={digest}\n")
else:
    # PR 语境（只测不推）：digest 空串输出——下游 skip-check 表达式可稳定求值
    out = os.environ.get("GITHUB_OUTPUT")
    if out and digest_out:
        with open(out, "a", encoding="utf-8") as fh:
            fh.write(f"{digest_out}=\n")
    print(f"digest={digest}")

# 写 skip-check 基线（input_hash 复算——与 skip-check.py 同源）
import hashlib  # noqa: E402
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
if is_push:
    bl = os.path.join(repo_root, ".github", "ci", "baseline")
    os.makedirs(bl, exist_ok=True)
    with open(os.path.join(bl, f"{name}.txt"), "w", encoding="utf-8") as fh:
        fh.write(f"{h.hexdigest()}|{build_base_ref}")
print(f"build-step {name} done（push={is_push}）")
