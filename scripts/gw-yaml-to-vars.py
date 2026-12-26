#!/usr/bin/env python3
"""gw-yaml-to-vars.py —— gateway.yaml 语义键 → gw_render_entries 渲染变量 映射表（唯一实现）

收敛：gateway.yaml（sample 语义键）→ 渲染模板 {{VAR}} 集的键名映射**一处定义**；
Makefile up / deploy_suite_run 共用本脚本做转换（消双处维护漂移——gw-mcp-dyn
RND-001 HOST_PORT_*/GATEWAY_* 缺失根因即语义键未转换直入渲染）。

用法: gw-yaml-to-vars.py <gateway.yaml> [> 输出渲染键 env]
输出: KEY=VALUE 行（gw_render_entries --config 可直接消费的渲染变量形态）
"""
import re
import sys

# 键名映射表（唯一事实源）：语义键 → 渲染模板变量名
# REQUIRED MAPPING：缺任一键快速失败（映射唯一实现契约）
MAPPING = {
    "https_port": "GW_HTTPS_PORT",
    "vpn_port": "VPN_PORT",
    "puid": "PUID",
    "pgid": "PGID",
    "sock_ro": "SOCK_RO",
    "selfcheck_port": "SELFCHECK_PORT",
    "network": "NETWORK",
    "site_domain": "SITE_DOMAIN",
    "image": "IMAGE_REF",
    "tls_cert": "TLS_CERT",
    "tls_key": "TLS_KEY",
    # components.* 子键 → 组网件 env（deploy_suite_run -e 传导）
    "components.tailscale": "GATEWAY_TAILSCALE",
    "components.easytier": "GATEWAY_EASYTIER",
    "components.cloudflared": "GATEWAY_CLOUDFLARED",
    "components.vpn": "GATEWAY_VPN",
}

# OPTIONAL MAPPING（需求方 2026-12-27 拍板：MAPPING 扩展 services.* 站点凭证键→
# 渲染/环境变量）。缺省不报错——gateway.yaml 无 services 节不受影响；mcp-gw
# sample 全键在位即传导。github token 不在此表：可空缺省语义（空=公共只读子集）
# 与 REQUIRED 契约冲突，由 mcp-gw Makefile 胶水按非空注入（GITHUB_MCP_TOKEN +
# GITHUB_PERSONAL_ACCESS_TOKEN 双键同值）。
OPTIONAL_MAPPING = {
    "services.jenkins_url": "JENKINS_URL",
    "services.jenkins_username": "JENKINS_USERNAME",
    "services.jenkins_api_token": "JENKINS_API_TOKEN",
    "services.gerrit_url": "GERRIT_URL",
    "services.gerrit_username": "GERRIT_USERNAME",
    "services.gerrit_http_password": "GERRIT_HTTP_PASSWORD",
    "services.confluence_url": "CONFLUENCE_URL",
    "services.confluence_personal_token": "CONFLUENCE_PERSONAL_TOKEN",
    "services.jira_url": "JIRA_URL",
    "services.jira_personal_token": "JIRA_PERSONAL_TOKEN",
}


def parse_yaml_flat(path):
    """极简双层 YAML 读取（顶层键 + components 子键；无第三方依赖）。"""
    out = {}
    cur_top = None
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line.strip() or line.strip().startswith("#"):
                continue
            m = re.match(r"^(\w+):\s*(.*)$", line)
            if m:
                cur_top = m.group(1)
                val = m.group(2).strip()
                if val:
                    out[cur_top] = val
                continue
            m = re.match(r"^\s+(\w+):\s*(.*)$", line)
            if m and cur_top:
                out[f"{cur_top}.{m.group(1)}"] = m.group(2).strip()
    return out


def main():
    if len(sys.argv) < 2:
        print("用法: gw-yaml-to-vars.py <gateway.yaml>", file=sys.stderr)
        return 1
    src = parse_yaml_flat(sys.argv[1])
    lines = []
    missing = []
    # SOLUTION/CONTAINER_NAME 恒等（方案固定）
    solution = src.get("SOLUTION", "gateway")
    lines.append(f"SOLUTION={solution}")
    lines.append(f"CONTAINER_NAME={src.get('CONTAINER_NAME', solution)}")
    for sem, var in sorted(MAPPING.items()):
        val = src.get(sem)
        if val is None or val == "":
            missing.append(sem)
            continue
        lines.append(f"{var}={val}")
    # OPTIONAL MAPPING：在场才传导（缺省静默跳过——gateway.yaml 无 services 节不受影响）
    for sem, var in sorted(OPTIONAL_MAPPING.items()):
        val = src.get(sem)
        if val:
            lines.append(f"{var}={val}")
    # PUID/PGID auto → 宿主探测（部署语境）
    if src.get("puid") in (None, "", "auto"):
        lines.append(f"PUID_AUTO={src.get('puid', 'auto')}")
    if missing:
        print("缺失语义键: " + " ".join(missing), file=sys.stderr)
        return 1
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
