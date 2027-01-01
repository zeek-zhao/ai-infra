#!/usr/bin/env python3
"""et-toml-derive —— ET 双实例 toml 自动派生（形态②变体；源 toml 只读复制零改动——幂等）。

用法: et-toml-derive.py <SOL_DIR>
读 gateway-net.yaml（components.easytier）：
  config_file        源 toml（需求方原件——只读派生源）
  host_config_file   host 实例源 toml（缺省=config_file 同源）
  shared_ipv4 / shared_dev_name   调试期默认 10.126.126.11 / easytier-a
  host_ipv4   / host_dev_name     调试期默认 10.126.126.12 / easytier-b
输出: compose/et-a.toml（shared 实例挂载源）+ compose/et-b.toml（host 实例挂载源）——0600。
gitignore 零入库（网络密钥随源）；仅替换 ^ipv4/^dev_name 两行，其余（网络名/密钥/对端）全量保留。
"""
import os
import re
import sys

import yaml

DEFAULTS = {
    "shared_ipv4": "10.126.126.11",
    "shared_dev_name": "easytier-a",
    "host_ipv4": "10.126.126.12",
    "host_dev_name": "easytier-b",
}


def derive(text, ipv4, dev):
    text, n1 = re.subn(r'(?m)^(\s*ipv4\s*=\s*")[^"]*(")',
                       lambda m: m.group(1) + ipv4 + m.group(2), text)
    text, n2 = re.subn(r'(?m)^(\s*dev_name\s*=\s*")[^"]*(")',
                       lambda m: m.group(1) + dev + m.group(2), text)
    return text, n1, n2


def main():
    if len(sys.argv) != 2:
        print("用法: et-toml-derive.py <SOL_DIR>", file=sys.stderr)
        return 2
    sol = os.path.abspath(sys.argv[1])
    with open(os.path.join(sol, "gateway-net.yaml"), encoding="utf-8") as fh:
        cfg = yaml.safe_load(fh) or {}
    et = (cfg.get("components") or {}).get("easytier") or {}
    src_a = str(et.get("config_file", "") or "")
    src_b = str(et.get("host_config_file", "") or "") or src_a
    if not src_a or not os.path.isfile(src_a):
        print(f"et-toml-derive: 源 toml 未配置/不存在: {src_a or '（空）'}", file=sys.stderr)
        return 1
    if not os.path.isfile(src_b):
        print(f"et-toml-derive: host 源 toml 不存在: {src_b}", file=sys.stderr)
        return 1
    ip_a = str(et.get("shared_ipv4", "") or DEFAULTS["shared_ipv4"])
    dev_a = str(et.get("shared_dev_name", "") or DEFAULTS["shared_dev_name"])
    ip_b = str(et.get("host_ipv4", "") or DEFAULTS["host_ipv4"])
    dev_b = str(et.get("host_dev_name", "") or DEFAULTS["host_dev_name"])
    with open(src_a, encoding="utf-8") as fh:
        base_a = fh.read()
    with open(src_b, encoding="utf-8") as fh:
        base_b = fh.read()
    ta, na1, na2 = derive(base_a, ip_a, dev_a)
    tb, nb1, nb2 = derive(base_b, ip_b, dev_b)
    for path, text, ip, dev, hits in (
        (os.path.join(sol, "compose", "et-a.toml"), ta, ip_a, dev_a, (na1, na2)),
        (os.path.join(sol, "compose", "et-b.toml"), tb, ip_b, dev_b, (nb1, nb2)),
    ):
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(text)
        os.chmod(path, 0o600)
        print(f"et-toml-derive: {path} 派生完成（ipv4={ip} dev_name={dev} 替换行 ipv4:{hits[0]} dev_name:{hits[1]}）")
    print("et-toml-derive: 源 toml 只读零改动；输出 0600 gitignore 零入库（网络密钥随源）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
