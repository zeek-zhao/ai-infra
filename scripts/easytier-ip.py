#!/usr/bin/env python3
"""easytier-ip.py —— EasyTier toml ipv4 提取（缺省 10.126.126.10——语义等价迁移）。"""
import sys

try:
    import yaml
    cfg = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
    src = ((cfg.get("components") or {}).get("easytier") or {}).get("config_file") or ""
except (OSError, yaml.YAMLError):
    src = ""
try:
    import re
    for line in open(src, encoding="utf-8"):
        m = re.match(r'^\s*ipv4\s*=\s*"(\d{1,3}(?:\.\d{1,3}){3})(?:/\d{1,2})?"', line)
        if m:
            print(m.group(1))
            sys.exit(0)
except OSError:
    pass
print("10.126.126.10")
