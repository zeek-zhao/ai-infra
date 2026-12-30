#!/usr/bin/env python3
# deploy/seed-provider.py —— BACKEND_API 声明（.env 渲染产物）→ magpie provider 幂等注册
# （操作→验证→重试；I2 播种钩子读 .env 键值——eval 形态退役）
#
# 用法: seed-provider.py --env-file <compose/.env> --name <容器名> [--provider-id ai-infra-backend]
# 行为（BACKEND_API 三项全填时；endpoint 自动归一 /chat/completions 后缀）：
#   rm（先清同名，含撞名「<id> 2」变体）→ add key=- → provider key 二次注入 → provider test 上游核验
# 任一步失败 → 重试（≤3）→ 仍失败 exit 1（上游/凭据问题时如实报红）
# 凭据红线：key 全程 .env→stdin→容器进程，零 argv 零日志。
import os
import subprocess
import sys
import time

RETRY = 3


def fail(msg):
    print("provider 注册失败: " + msg, file=sys.stderr)
    sys.exit(1)


def sh(args, stdin_text=None):
    return subprocess.run(args, input=stdin_text, capture_output=True, text=True)


def read_env(env_path):
    vals = {}
    for ln in open(env_path, encoding="utf-8"):
        ln = ln.rstrip("\n")
        if "=" in ln and not ln.startswith("#"):
            k, v = ln.split("=", 1)
            vals[k] = v
    return vals


def listed(container, provider_id):
    r = sh(["docker", "exec", container, "magpie", "provider", "test", provider_id])
    # test 通过=provider 在位且上游可用（最硬核验）
    return r.returncode == 0 and "✓" in r.stdout


def main():
    argv = sys.argv[1:]
    env_path = ""
    container = ""
    provider_id = "ai-infra-backend"
    i = 0
    while i < len(argv):
        if argv[i] == "--env-file":
            env_path = argv[i + 1]
            i += 2
        elif argv[i] == "--name":
            container = argv[i + 1]
            i += 2
        elif argv[i] == "--provider-id":
            provider_id = argv[i + 1]
            i += 2
        else:
            i += 1
    if not env_path or not os.path.isfile(env_path):
        fail(".env 不存在: " + env_path + "（先 make env）")
    if not container:
        fail("缺 --name <容器名>")

    ev = read_env(env_path)
    endpoint = ev.get("BACKEND_API_ENDPOINT", "").strip()
    if endpoint.endswith("/chat/completions"):
        endpoint = endpoint[: -len("/chat/completions")]
    model = ev.get("BACKEND_API_MODEL", "").strip()
    key = ev.get("BACKEND_API_KEY", "").strip()
    if not endpoint or not model:
        print("backend_api endpoint/model 未配全——跳过 provider 播种（裸网关）")
        return
    if not key:
        fail("BACKEND_API_KEY 空——无法注册 provider（填值后 make reload）")

    last = ""
    ok = False
    for attempt in range(1, RETRY + 1):
        r = sh(["docker", "exec", container, "magpie", "provider", "rm", provider_id])
        time.sleep(1)
        r = sh(["docker", "exec", "-i", "-e", "MG_URL=" + endpoint, "-e", "MG_MODEL=" + model,
                container, "sh", "-c",
                'exec magpie provider add "' + provider_id + '" url="$MG_URL" key=- models="$MG_MODEL"'],
               stdin_text=key)
        if r.returncode != 0:
            last = (r.stderr or r.stdout).strip()[:160]
            time.sleep(1)
            continue
        r = sh(["docker", "exec", "-i", container, "magpie", "provider", "key", provider_id, "-"],
               stdin_text=key)
        if r.returncode != 0:
            last = (r.stderr or r.stdout).strip()[:160]
            time.sleep(1)
            continue
        rt = sh(["docker", "exec", container, "magpie", "provider", "test", provider_id])
        if rt.returncode == 0:
            print("provider 已注册并验证: " + provider_id + " → " + endpoint + " (" + model + ")")
            ok = True
            break
        last = "provider test 未通过: " + (rt.stdout or rt.stderr).strip()[:120]
        time.sleep(1)
    if not ok:
        fail(last or "未知失败")


if __name__ == "__main__":
    sys.exit(main())
