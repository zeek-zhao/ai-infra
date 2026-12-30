#!/usr/bin/env python3
# deploy/seed-provider.py —— backend_api 声明 → magpie provider 幂等注册（操作→验证→重试）
#
# 用法: seed-provider.py <config.yaml> --name <容器名> [--provider-id ai-infra-backend]
# 行为（backend_api 三项全填时；endpoint 自动归一 /chat/completions 后缀）：
#   1. rm 同名（magpie add 撞名会自动改名生成半残副本，必须先清且验证清掉）
#   2. add url=<endpoint> key=- models=<model>（key 走 stdin 零 argv）
#   3. provider key <id> -（二次注入——add 单步落键不稳，运行态网关 403 实证）
#   4. 验证：providers 在册 且 （掩码尾4=声明尾4 或 provider test 通过）
# 任一步未确认生效 → 重试（≤3）→ 仍失败 exit 1
# 凭据红线：key 全程 stdin→容器进程，零 argv 零日志。
import os
import subprocess
import sys
import time

import yaml

RETRY = 3


def fail(msg: str) -> None:
    print(f"provider 注册失败: {msg}", file=sys.stderr)
    sys.exit(1)


def sh(args, stdin_text=None):
    return subprocess.run(args, input=stdin_text, capture_output=True, text=True)


def providers_lines(container):
    r = sh(["docker", "exec", container, "magpie", "providers"])
    if r.returncode != 0:
        return None
    return r.stdout.splitlines()


def find_row(container, provider_id):
    """providers 表按第 1 列（provider id）精确匹配 → (行文本, key 掩码 token)
    撞名副本行（NAME 含空格被拆 token，如 cols[1]=="2"）不误判"""
    lines = providers_lines(container)
    if lines is None:
        return None, ""
    for line in lines:
        cols = line.split()
        if len(cols) >= 1 and cols[0] == provider_id and (len(cols) < 2 or not cols[1].isdigit()):
            masked = next((c for c in cols if "…" in c or c.startswith(("●", "•"))), "")
            return {"line": line, "masked": masked}, line
    return None, ""


def listed(container, provider_id) -> bool:
    row, _ = find_row(container, provider_id)
    return row is not None


def main() -> None:
    argv = sys.argv[1:]
    container = ""
    provider_id = "ai-infra-backend"
    cfg_path = ""
    i = 0
    while i < len(argv):
        if argv[i] == "--name":
            if i + 1 >= len(argv):
                fail("--name 缺值")
            container = argv[i + 1]
            i += 2
        elif argv[i] == "--provider-id":
            if i + 1 >= len(argv):
                fail("--provider-id 缺值")
            provider_id = argv[i + 1]
            i += 2
        else:
            cfg_path = argv[i]
            i += 1
    if not container:
        fail("缺 --name <容器名>")
    if not cfg_path:
        fail("缺配置文件参数")
    try:
        d = yaml.safe_load(open(cfg_path, encoding="utf-8")) or {}
    except yaml.YAMLError as e:
        fail(f"YAML 语法错误: {e}")
    backend = d.get("backend_api") or {}
    endpoint = str(backend.get("endpoint") or "").strip().removesuffix("/chat/completions")
    model = str(backend.get("model") or "").strip()
    key = str(backend.get("api_key") or "").strip()
    if not endpoint or not model:
        print("backend_api endpoint/model 未配全——跳过 provider 播种（裸网关）")
        return

    suffix = key[-4:] if key else ""
    last = ""
    ok = False
    for _attempt in range(1, RETRY + 1):
        # 1. 先清同名（撞名自动改名半残副本防护；验证清掉）
        sh(["docker", "exec", container, "magpie", "provider", "rm", provider_id])
        time.sleep(1)
        if listed(container, provider_id):
            last = "同名 provider 清理失败（rm 静默失败）"
            continue
        # 2. add（key 走 stdin）
        r = sh(["docker", "exec", "-i", "-e", f"MG_URL={endpoint}", "-e", f"MG_MODEL={model}",
                container, "sh", "-c",
                'exec magpie provider add "' + provider_id + '" url="$MG_URL" key=- models="$MG_MODEL"'],
               stdin_text=key)
        if r.returncode != 0:
            last = (r.stderr or r.stdout).strip()[:160]
            time.sleep(1)
            continue
        if not listed(container, provider_id):
            last = "add 后未见注册"
            time.sleep(1)
            continue
        # 3. key 二次注入（add 单步落键不稳——运行态网关 403 实证）
        r = sh(["docker", "exec", "-i", container, "magpie", "provider", "key", provider_id, "-"],
               stdin_text=key)
        if r.returncode != 0:
            last = (r.stderr or r.stdout).strip()[:160]
            time.sleep(1)
            continue
        # 4. 验证：在册 + provider test 通过（上游真实性核验；掩码跨版本格式不稳故用 test）
        if not listed(container, provider_id):
            last = "key 注入后未见注册"
            time.sleep(1)
            continue
        rt = sh(["docker", "exec", container, "magpie", "provider", "test", provider_id])
        if "✗" in rt.stdout or rt.returncode != 0:
            last = "provider test 未通过: " + (rt.stdout or rt.stderr).strip()[:120]
            time.sleep(1)
            continue
        print(f"provider 已注册并验证: {provider_id} → {endpoint} ({model})")
        ok = True
        break
    if not ok:
        fail(last or "未知失败")


if __name__ == "__main__":
    sys.exit(main())
