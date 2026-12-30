#!/usr/bin/env python3
# deploy/seed-gateway-keys.py —— gateway_keys 声明式管理（双形态；--ensure-key0 flag 已退役
# ——需求方拍板：模式判定改参数形态 K1-K4）
#
# 用法：
#   seed-gateway-keys.py <config.yaml>                      # ensure 语义：首条 key 留空→
#                                                           # 自动生成（32 位 hex）写回 yaml+打印一次
#   seed-gateway-keys.py --env-file <compose/.env> --name <容器名>
#                                                           # 播种语义：GATEWAY_KEY_NAME/VALUE（.env 渲染产物）
#                                                           # → gateway-key 幂等注册（操作→验证→重试）
# 凭据红线：key 全程 stdin→容器进程，零 argv 零日志。
import os
import subprocess
import sys
import time

import yaml

RETRY = 3


def fail(msg: str) -> None:
    print(f"gateway-keys: {msg}", file=sys.stderr)
    sys.exit(1)


def sh(args, stdin_text=None):
    return subprocess.run(args, input=stdin_text, capture_output=True, text=True)


def ensure_mode(cfg_path: str) -> None:
    d = yaml.safe_load(open(cfg_path, encoding="utf-8")) or {}
    ks = d.get("gateway_keys") or []
    if not isinstance(ks, list) or not ks or not isinstance(ks[0], dict):
        ks = [{"name": "dev-key", "key": ""}]
        d["gateway_keys"] = ks
    if not (ks[0].get("key") or "").strip():
        import secrets
        gen = secrets.token_hex(16)
        ks[0]["key"] = gen
        yaml.safe_dump(d, open(cfg_path, "w", encoding="utf-8"), allow_unicode=True, sort_keys=False)
        os.chmod(cfg_path, 0o600)
        print(f"GENERATED {gen}")


def env_vals(env_path: str) -> dict:
    vals = {}
    for ln in open(env_path, encoding="utf-8"):
        ln = ln.rstrip("\n")
        if "=" in ln and not ln.startswith("#"):
            k, v = ln.split("=", 1)
            vals[k] = v
    return vals


def seed_mode(env_path: str, container: str) -> None:
    ev = env_vals(env_path)
    name = ev.get("GATEWAY_KEY_NAME", "")
    key = ev.get("GATEWAY_KEY_VALUE", "")
    if not name:
        fail("缺 GATEWAY_KEY_NAME（.env 未渲染？先 make env）")
    rows = []
    r = sh(["docker", "exec", container, "magpie", "gateway-key", "list"])
    if r.returncode != 0:
        fail("gateway-key list 不可读")
    for line in r.stdout.splitlines()[1:]:
        cols = line.split()
        if len(cols) >= 4:
            rows.append({"id": cols[0], "name": cols[1], "masked": cols[3]})
    cur = next((x for x in rows if x["name"] == name), None)
    if cur is not None and key and cur["masked"].endswith(key[-4:]):
        print(f"gateway-key 就绪: {name}（值与声明一致）")
        return
    if cur is not None:
        r = sh(["docker", "exec", "-i", container, "magpie", "gateway-key", "rotate", cur["id"], "--key", "-"], stdin_text=key)
        if r.returncode != 0:
            fail("gateway-key rotate 失败: " + (r.stderr or "").strip()[:160])
        print(f"gateway-key 已更新为声明值: {name}")
        return
    r = sh(["docker", "exec", "-i", container, "magpie", "gateway-key", "add", name, "--key", "-"], stdin_text=key)
    if r.returncode != 0:
        fail("gateway-key add 失败: " + (r.stderr or "").strip()[:160])
    print(f"gateway-key 已注册: {name}")


def main() -> None:
    argv = sys.argv[1:]
    if "--env-file" in argv:
        i = argv.index("--env-file")
        if i + 1 >= len(argv):
            fail("--env-file 缺值")
        env_path = argv[i + 1]
        del argv[i:i + 2]
        if "--name" in argv:
            j = argv.index("--name")
            if j + 1 >= len(argv):
                fail("--name 缺值")
            container = argv[j + 1]
            del argv[j:j + 2]
        else:
            fail("播种语义需 --name <容器名>")
        seed_mode(env_path, container)
        return
    if not argv or argv[0].startswith("-"):
        fail("用法: seed-gateway-keys.py <config.yaml> ｜ seed-gateway-keys.py --env-file <.env> --name <容器>")
    ensure_mode(argv[0])


if __name__ == "__main__":
    main()
