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
    # （v4.2：components 组件对象形态——布尔由后置推导，见 GW_COMPONENTS 段）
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
    """极简 YAML 读取（顶层键 + components 三层子键 components.<comp>.<key>；零依赖）。

    v4.2 直接值形态：components 组件对象三层嵌套（tailscale.authkey 等）；
    兼容 v4.1 布尔形态（components.tailscale: false）。
    """
    out = {}
    cur_top = None
    cur_sub = None
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line.strip() or line.strip().startswith("#"):
                continue
            indent = len(line) - len(line.lstrip(" "))
            m = re.match(r"^(\w+):\s*(.*)$", line)
            if m and indent == 0:
                cur_top = m.group(1)
                cur_sub = None
                val = m.group(2).strip().strip(chr(34)).strip(chr(39))
                if val:
                    out[cur_top] = val
                continue
            m = re.match(r"^\s+(\w+):\s*(.*)$", line)
            if m and cur_top:
                val = m.group(2).strip().strip(chr(34)).strip(chr(39))
                if indent >= 4 and cur_sub and cur_top == "components":
                    # v4.2 三层：components.<comp>.<key>（直接值/文件路径形态）
                    out[f"components.{cur_sub}.{m.group(1)}"] = val.strip('"').strip("'")
                    continue
                cur_sub = m.group(1)
                if val:
                    out[f"{cur_top}.{cur_sub}"] = val
                continue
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
    # v4.2 组件对象形态：components.<comp> 在场=组网件 env true（兼容布尔形态）；
    # 凭据/配置三层键 → env 直出（deploy.py answers 消费——直接值/文件路径形态）
    for comp in ("tailscale", "easytier", "cloudflared"):
        # v4.2 对象形态：任一三层键在场=启用；兼容布尔形态（false=关）
        comp_on = any(k.startswith(f"components.{comp}.") for k in src) or \
            src.get(f"components.{comp}") not in (None, "false", "", "none")
        lines.append(f"GATEWAY_{comp.upper()}={'true' if comp_on else 'false'}")
    lines.append(f"GATEWAY_VPN={src.get('components.vpn', 'none')}")
    for sem, var in (("components.tailscale.authkey", "TS_AUTHKEY"),
                     ("components.tailscale.api_key", "TS_API_KEY"),
                     ("components.tailscale.hostname", "TS_HOSTNAME"),
                     ("components.easytier.config_file", "EASYTIER_CONFIG_FILE"),
                     ("components.easytier.gate_ip", "EASYTIER_GATE_IP"),
                     ("components.cloudflared.email", "CF_EMAIL"),
                     ("components.cloudflared.api_key", "CF_API_KEY"),
                     ("components.cloudflared.hostname", "CF_HOSTNAME")):
        val = src.get(sem)
        if val:
            lines.append(f"{var}={val}")
    if missing:
        print("缺失语义键: " + " ".join(missing), file=sys.stderr)
        return 1
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
