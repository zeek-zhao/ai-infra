#!/usr/bin/env python3
# deploy-args.py —— magpie-gw.yaml（配置唯一源）→ docker run 参数 / 预检
#
# 用法：
#   deploy-args.py <config.yaml> --image <image> --volume <vol> --network <net> --certs <dir>
#     输出 docker run 追加参数（不含 -d --name，由 Makefile 统一拼装）
#   deploy-args.py --check <config.yaml>
#     只做配置预检（结构/占位/端口 schema/证书在位），退出码 0/1
#
# 凭据红线：只输出结构参数，绝不输出 api_key 值。
import os
import re
import secrets
import sys
import shlex

import yaml


def fail(msg: str) -> None:
    print(f"配置预检失败: {msg}", file=sys.stderr)
    sys.exit(1)


def load(path: str) -> dict:
    if not os.path.isfile(path):
        fail(f"配置不存在: {path}（先 make config）")
    try:
        with open(path, encoding="utf-8") as f:
            return yaml.safe_load(f) or {}
    except yaml.YAMLError as e:
        fail(f"YAML 语法错误: {e}")


def _hostport(x) -> bool:
    """合法宿主端口：int 或纯数字串"""
    return isinstance(x, int) or (isinstance(x, str) and x.isdigit())


def norm_ports(ports):
    """ports 配置 → docker -p 参数列表（Makefile/自检共用唯一实现）。

    兼容形态（D29 默认零暴露：空 None/{}/[] → 不带 -p）：
    1. 字典（唯一推荐写法）{容器端口: 宿主绑定}——键=magpie 容器内端口（3425=gateway API /
       3430=web 面板），宿主绑定三形态：
       a) 3425（int 或数字串）      → -p 3425:3425（宿主全部网卡）
       b) "127.0.0.1:3425"（ip:宿主端口）→ -p 127.0.0.1:3425:3425（仅回环，推荐）
       c) 完整 docker -p 右值（含宿主端口+容器端口两段/三段）原样透传
    2. 列表（块级/内联）：每项=完整 docker -p 右值字符串，如 ["3425:3425"]
    """
    if not ports:
        return []
    out = []
    if isinstance(ports, dict):
        for k, v in ports.items():
            cp = str(k)
            if not cp.isdigit():
                fail(f"ports 键必须是容器端口数字（magpie: 3425=gateway API / 3430=web 面板），得到 {k!r}")
            if _hostport(v):
                out += ["-p", f"{v}:{cp}"]
            elif isinstance(v, str) and v.count(":") == 1:
                left, right = v.split(":")
                if left.replace(".", "").isdigit() and "." in left:
                    out += ["-p", f"{v}:{cp}"]          # ip:宿主端口 → 补容器端口段
                elif left.isdigit() and right.isdigit():
                    out += ["-p", v]                     # 宿主端口:容器端口 原样
                else:
                    fail(f"ports[{k}]={v!r} 不是合法宿主绑定：应为 宿主端口数字 / ip:宿主端口 / 宿主端口:容器端口")
            elif isinstance(v, str) and 2 <= v.count(":") <= 3:
                out += ["-p", v]                          # 完整 docker -p 右值（ip:宿主:容器[:proto]）
            else:
                fail(f"ports[{k}]={v!r} 不是合法宿主绑定：应为 宿主端口数字 / ip:宿主端口 / docker -p 右值")
    elif isinstance(ports, list):
        for v in ports:
            if not isinstance(v, str) or ":" not in v:
                fail(f"ports 列表项 {v!r} 必须为完整 docker -p 右值字符串（如 \"3425:3425\"）")
            out += ["-p", v]
    else:
        fail("ports 必须为 {}（默认零暴露）/ 字典（唯一推荐写法）/ 列表（docker -p 右值）")
    return out


def host_port_of(ports, cp: str) -> str:
    """ports 声明 → 容器端口 cp 对应的宿主端口（未映射=容器端口自身）"""
    v = None
    if isinstance(ports, dict):
        v = ports.get(cp, ports.get(int(cp)) if cp.isdigit() else None)
    elif isinstance(ports, list):
        for item in ports:
            seg = str(item).split(":")
            if (len(seg) == 2 and seg[1] == cp) or (len(seg) >= 3 and seg[-1] == cp):
                v = item
                break
    if v is None:
        return cp
    s = str(v)
    if s.isdigit():
        return s
    seg = s.split(":")
    if len(seg) == 2:
        return seg[1] if ("." in seg[0]) else seg[0]  # ip:宿主端口 → 宿主端口；宿主:容器 → 宿主
    if len(seg) >= 3:
        return seg[1]
    return cp


def main() -> None:
    argv = sys.argv[1:]
    check = "--check" in argv
    if check:
        argv.remove("--check")
    mode = next((m for m in ("--ensure-key0", "--host-port") if m in argv), "")
    if mode:
        argv.remove(mode)
    if not argv:
        fail("缺配置文件参数")

    cfg_path = argv[0]
    if mode == "--ensure-key0":
        # gateway_keys[0].key 留空 → 自动生成（32 位 hex，网页/API 兼容）并写回本地 yaml（0600）
        d = load(cfg_path)
        ks = d.get("gateway_keys") or []
        if ks and isinstance(ks[0], dict) and not (ks[0].get("key") or "").strip():
            gen = secrets.token_hex(16)
            ks[0]["key"] = gen
            yaml.safe_dump(d, open(cfg_path, "w", encoding="utf-8"), allow_unicode=True, sort_keys=False)
            os.chmod(cfg_path, 0o600)
            print(f"GENERATED {gen}")
        return
    if mode == "--host-port":
        if len(argv) <= 1:
            fail("--host-port 需 <容器端口> 参数（用法: deploy-args.py <config> --host-port <容器端口>）")
        d = load(cfg_path)
        print(host_port_of(d.get("ports") or {}, argv[1]))
        return
    opts = {}
    for flag, key in (("--image", "image"), ("--volume", "volume"),
                      ("--network", "network"), ("--certs", "certs")):
        if flag in argv:
            i = argv.index(flag)
            if i + 1 >= len(argv):
                fail(f"{flag} 缺值")
            opts[key] = argv[i + 1]

    d = load(cfg_path)

    # ── 预检（up 前与 check 目标共用）──
    ports = d.get("ports") or {}
    backend = d.get("backend_api") or {}
    if not isinstance(backend, dict):
        fail("backend_api 必须为映射（endpoint/api_key/model）")
    for k in ("endpoint", "api_key", "model"):
        if not isinstance(backend.get(k, ""), str):
            fail(f"backend_api.{k} 必须为字符串（样例=空占位）")
    filled = [k for k in ("endpoint", "api_key", "model") if backend.get(k)]
    if filled and len(filled) < 3:
        fail(f"backend_api 三项须全填或全空，当前仅填: {','.join(filled)}")
    gkeys = d.get("gateway_keys") or []
    if not isinstance(gkeys, list):
        fail("gateway_keys 必须为列表 [{name, key}]（key 空=自动生成模式）")
    for k in gkeys:
        if not isinstance(k, dict) or not isinstance(k.get("name"), str) or not k["name"].strip():
            fail(f"gateway_keys 条目须含非空 name: {k!r}")
        if not isinstance(k.get("key", ""), str):
            fail(f"gateway_keys[{k['name']}].key 必须为字符串（空=自动生成模式）")
    tls = d.get("tls") or {}
    tls_on = bool(tls.get("enabled"))
    port_args = norm_ports(ports)
    if tls_on and not check:
        certs_dir = opts.get("certs", "")
        crt = os.path.join(certs_dir, "magpie-gw.crt")
        key = os.path.join(certs_dir, "magpie-gw.key")
        if not (crt and os.path.isfile(crt) and key and os.path.isfile(key)):
            fail("tls.enabled=true 但证书缺失：先 make certs")
    if check:
        image = d.get("image") or opts.get("image", "")
        if not image:
            fail("image 未配置")
        print(f"预检通过: {cfg_path}（ports={len(port_args)//2} 映射, backend_api={'全填' if len(filled) == 3 else '空占位'}, gateway_keys={len(gkeys)} 条, tls={'开' if tls_on else '关'}）")
        return

    # ── docker run 参数拼装 ──
    args = []
    args += ["--restart", str(d.get("restart") or "unless-stopped")]
    args += ["--network", opts.get("network") or str(d.get("network") or "bridge")]
    volume = opts.get("volume") or str(d.get("volume") or "magpie-gw-config")
    args += ["-v", f"{volume}:/config"]
    gateway_addr = str(d.get("gateway_addr") or "0.0.0.0:3425")
    args += ["-e", f"MAGPIE_ADDR={gateway_addr}"]
    if tls_on:
        certs_dir = opts["certs"]
        args += ["-v", f"{certs_dir}:/run/magpie-tls:ro"]
        args += ["-e", f"MAGPIE_TLS_CERT={d['tls'].get('cert') or '/run/magpie-tls/magpie-gw.crt'}"]
        args += ["-e", f"MAGPIE_TLS_KEY={d['tls'].get('key') or '/run/magpie-tls/magpie-gw.key'}"]
    for a in port_args:
        args += [a]

    image = d.get("image") or opts.get("image")
    if not image:
        fail("image 未配置（config 或 --image 必居其一）")

    cmd = ["serve"]
    if d.get("web_enable"):
        cmd = ["web", "--addr", str(d.get("panel_addr") or "0.0.0.0:3430"), "--no-open"]
        # 统一口径：网页登录 key= gateway_keys 首条声明值（MAGPIE_WEB_KEY 稳定可复用）
        # 经 0600 env-file 注入（值不落 docker run argv）；up 在容器启动后即删该文件。
        web_key = gkeys[0].get("key", "") if gkeys else ""
        if web_key and len(web_key) >= 16 and re.fullmatch(r"[A-Za-z0-9._~-]+", web_key):
            env_path = os.path.join(os.path.dirname(os.path.abspath(cfg_path)), ".magpie-gw.env")
            with open(env_path, "w", encoding="utf-8") as f:
                f.write(f"MAGPIE_WEB_KEY={web_key}\n")
            os.chmod(env_path, 0o600)
            args += ["--env-file", env_path]
        elif web_key:
            print("提示: gateway_keys 首条值不满足网页 key 约束（16+ 位，仅字母数字与 - . _ ~）——网页登录 key 退化为每次启动随机（见启动日志链接）", file=sys.stderr)

    print(" ".join(shlex.quote(a) for a in args + [image] + cmd))


if __name__ == "__main__":
    main()
