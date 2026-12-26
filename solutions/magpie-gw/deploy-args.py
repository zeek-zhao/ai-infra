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


def main() -> None:
    argv = sys.argv[1:]
    check = "--check" in argv
    if check:
        argv.remove("--check")
    if not argv:
        fail("缺配置文件参数")

    cfg_path = argv[0]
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
    if not isinstance(ports, dict):
        fail("ports 必须为映射（容器端口 → docker -p 值）或空 {}")
    for k, v in ports.items():
        if not isinstance(v, str) or v.count(":") < 1:
            fail(f"ports[{k}]={v!r} 不是合法 docker -p 值")
    backend = d.get("backend_api") or {}
    if not isinstance(backend, dict):
        fail("backend_api 必须为映射（endpoint/api_key/model）")
    for k in ("endpoint", "api_key", "model"):
        if not isinstance(backend.get(k, ""), str):
            fail(f"backend_api.{k} 必须为字符串（样例=空占位）")
    filled = [k for k in ("endpoint", "api_key", "model") if backend.get(k)]
    if filled and len(filled) < 3:
        fail(f"backend_api 三项须全填或全空，当前仅填: {','.join(filled)}")
    tls = d.get("tls") or {}
    tls_on = bool(tls.get("enabled"))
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
        print(f"预检通过: {cfg_path}（ports={len(ports)} 映射, backend_api={'全填' if len(filled) == 3 else '空占位'}, tls={'开' if tls_on else '关'}）")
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
    for _k, v in ports.items():
        args += ["-p", str(v)]

    image = d.get("image") or opts.get("image")
    if not image:
        fail("image 未配置（config 或 --image 必居其一）")

    cmd = ["serve"]
    if d.get("web_enable"):
        cmd = ["web", "--addr", str(d.get("panel_addr") or "0.0.0.0:3430"), "--no-open"]

    print(" ".join(shlex.quote(a) for a in args + [image] + cmd))


if __name__ == "__main__":
    main()
