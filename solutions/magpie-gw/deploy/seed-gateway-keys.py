#!/usr/bin/env python3
# seed-gateway-keys.py —— gateway_keys 声明 → magpie gateway-key 幂等注册（操作→验证→重试）
#
# 用法: seed-gateway-keys.py <config.yaml> --name <容器名>
# 逐条 [{name, key}] 行为：
#   key 填值：未注册→add --key -（stdin）；已注册且掩码尾4=声明值尾4→skip（值一致）；
#             已注册但值不同→rotate --key -（stdin，换值保名/保限流）
#   key 留空：未注册→add（magpie 自动生成，凭据在 make 输出打印一次）；已注册→skip（沿用既有值）
# 凭据红线：key 值全程 stdin→容器进程，零 argv 零日志入库；stdout 只出状态行与自动生成凭据（一次性）。
import os
import subprocess
import sys
import time

import yaml

RETRY = 3


def fail(msg: str) -> None:
    print(f"gateway-keys 注册失败: {msg}", file=sys.stderr)
    sys.exit(1)


def sh(args, stdin_text=None):
    return subprocess.run(args, input=stdin_text, capture_output=True, text=True)


def key_rows(container):
    """gateway-key list → [{id, name, masked}]；不可读返回 None"""
    r = sh(["docker", "exec", container, "magpie", "gateway-key", "list"])
    if r.returncode != 0:
        return None
    rows = []
    for line in r.stdout.splitlines()[1:]:  # 首行=表头
        cols = line.split()
        if len(cols) >= 4:
            rows.append({"id": cols[0], "name": cols[1], "masked": cols[3]})
    return rows


def find(rows, name):
    for r in rows or []:
        if r["name"] == name:
            return r
    return None


def main() -> None:
    argv = sys.argv[1:]
    if "--ensure-key0" in argv:
        # gateway_keys[0].key 留空 → 自动生成（32 位 hex，网页/API 兼容）并写回本地 yaml（0600）
        # （原 deploy-args --ensure-key0 职责迁移于此——R1 退役）
        # 参数白名单（F6）：--/- 前缀值会被误当 yaml 路径消费——直接 fail+用法提示
        if len(argv) < 2 or not argv[1] or argv[1].startswith("-"):
            fail("用法: seed-gateway-keys.py --ensure-key0 <config.yaml>（--ensure-key0 为模式 flag，"
                 "其后参数必须是 yaml 路径——flag 值不可作为路径消费）")
        cfg = yaml.safe_load(open(argv[1], encoding="utf-8")) or {}
        ks = cfg.get("gateway_keys") or []
        if ks and isinstance(ks[0], dict) and not (ks[0].get("key") or "").strip():
            import secrets
            gen = secrets.token_hex(16)
            ks[0]["key"] = gen
            yaml.safe_dump(cfg, open(argv[0], "w", encoding="utf-8"), allow_unicode=True, sort_keys=False)
            os.chmod(argv[0], 0o600)
            print(f"GENERATED {gen}")
        return
    container = ""
    if "--name" in argv:
        i = argv.index("--name")
        if i + 1 >= len(argv):
            fail("--name 缺值")
        container = argv[i + 1]
        del argv[i:i + 2]
    else:
        fail("缺 --name <容器名>")
    if not argv:
        fail("缺配置文件参数")
    try:
        cfg = yaml.safe_load(open(argv[0], encoding="utf-8")) or {}
    except yaml.YAMLError as e:
        fail(f"YAML 语法错误: {e}")

    keys = cfg.get("gateway_keys") or []
    if not isinstance(keys, list):
        fail("gateway_keys 必须为列表 [{name, key}]")
    entries = []
    for k in keys:
        if not isinstance(k, dict) or not isinstance(k.get("name"), str) or not k["name"].strip():
            fail(f"gateway_keys 条目须含非空 name: {k!r}")
        if not isinstance(k.get("key", ""), str):
            fail(f"gateway_keys[{k['name']}].key 必须为字符串（空=自动生成模式）")
        entries.append((k["name"].strip(), k.get("key", "")))
    if not entries:
        print("gateway_keys 未声明——跳过（容器内 API 免 key；经宿主端口访问需手动 gateway-key add）")
        return

    unresolved = []
    for name, key in entries:
        ok = False
        last = ""
        for _attempt in range(1, RETRY + 1):
            rows = key_rows(container)
            if rows is None:
                last = "gateway-key list 不可读"
                time.sleep(1)
                continue
            cur = find(rows, name)
            if cur is None:
                if key:
                    r = sh(["docker", "exec", "-i", container, "magpie", "gateway-key", "add", name, "--key", "-"], stdin_text=key)
                else:
                    r = sh(["docker", "exec", container, "magpie", "gateway-key", "add", name])
                if r.returncode != 0:
                    last = (r.stderr or r.stdout).strip()[:160]
                    time.sleep(1)
                    continue
                if not key and r.stdout.strip():
                    print(f"gateway-key 自动生成（仅此一次，请自行抄存）[{name}]: {r.stdout.strip()}")
                cur = find(key_rows(container), name)
                if cur is None:
                    last = "add 后未见注册"
                    time.sleep(1)
                    continue
            if key:
                suffix = key[-4:]
                if cur["masked"].endswith(suffix):
                    print(f"gateway-key 就绪: {name}（值与声明一致）")
                    ok = True
                    break
                r = sh(["docker", "exec", "-i", container, "magpie", "gateway-key", "rotate", cur["id"], "--key", "-"], stdin_text=key)
                if r.returncode != 0:
                    last = (r.stderr or r.stdout).strip()[:160]
                    time.sleep(1)
                    continue
                cur = find(key_rows(container), name)
                if cur and cur["masked"].endswith(suffix):
                    print(f"gateway-key 已更新为声明值: {name}")
                    ok = True
                    break
                last = "rotate 后掩码不符"
                time.sleep(1)
            else:
                print(f"gateway-key 就绪: {name}（沿用既有值）")
                ok = True
                break
        if not ok:
            unresolved.append(f"{name}: {last}")
    if unresolved:
        fail("; ".join(unresolved))
    print(f"gateway-keys 注册完成: {len(entries)} 条（幂等）")


if __name__ == "__main__":
    main()
