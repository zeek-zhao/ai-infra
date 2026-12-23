#!/usr/bin/env python3
# .github/ci/preload.py —— gateway/mcp-gw 发行包预下载（版本单源=Dockerfile ARG）
# 解析 docker/Dockerfile.<名> 的 ARG 版本 → 生成官方上游 URL → 下载到 docker/<名>/。
# （buildkit 大文件直连下载间歇失败——宿主/CI 下载后 COPY；.gitignore 不入库）
import os
import re
import sys
import urllib.request

name = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(os.path.dirname(here))  # .github/ci/ → 仓根
df = os.path.join(root, "docker", f"Dockerfile.{name}")
s = open(df, encoding="utf-8").read()


def arg(k, default=""):
    m = re.search(rf"ARG {k}=(\S+)", s)
    return m.group(1).lstrip("v") if m else default


dest = os.path.join(root, "docker", name)
os.makedirs(dest, exist_ok=True)

files = []
if name == "gateway":
    xray = arg("XRAY_VERSION")
    sb = arg("SINGBOX_VERSION")
    files = [
        (f"https://github.com/XTLS/Xray-core/releases/download/v{xray}/Xray-linux-64.zip",
         "Xray-linux-64.zip"),
        (f"https://github.com/SagerNet/sing-box/releases/download/v{sb}/sing-box-{sb}-linux-amd64.tar.gz",
         "sing-box-linux-amd64.tar.gz"),
    ]
elif name == "mcp-gw":
    gh = arg("GITHUB_MCP_VERSION")
    gh = gh if gh.startswith("v") else "v" + gh
    files = [
        (f"https://github.com/github/github-mcp-server/releases/download/{gh}/github-mcp-server_{gh.lstrip('v')}_Linux_x86_64.tar.gz",
         "github-mcp-server_Linux_x86_64.tar.gz"),
        (f"https://github.com/github/github-mcp-server/releases/download/{gh}/github-mcp-server_{gh.lstrip('v')}_checksums.txt",
         "checksums.txt"),
        ("https://github.com/caddyserver/caddy/releases/download/v2.11.9/caddy_2.11.9_linux_amd64.tar.gz",
         "caddy_2.11.9_linux_amd64.tar.gz"),
    ]
else:
    print(f"preload: {name} 无预下载清单")
    sys.exit(0)

for url, fn in files:
    out = os.path.join(dest, fn)
    if os.path.isfile(out) and os.path.getsize(out) > 0:
        print(f"preload: {fn} 已在位（跳过）")
        continue
    print(f"preload: {url} → {out}")
    urllib.request.urlretrieve(url, out)
    print(f"preload ok: {fn} ({os.path.getsize(out)} bytes)")
