# Dockerfile.mcp-gw

| 项 | 值 |
|---|---|
| FROM | base（需求方 2026-12-23：基于基础镜像） |
| 全名 | ghcr.io/zeek-zhao/ai-infra/mcp-gw:<tag> |
| 职责 | MCP 聚合网关：四站 MCP server + supergateway + Caddy |

## 端口
| 端口 | 服务 | 宿主映射 |
|---|---|---|
| 8888 | MCP 服务（streamableHttp） | ❌ 经 gateway 反代 |

## 组成
- supergateway 2.7.0、PyYAML 6.0.2、Caddy（apt 仓锁定）
- gerrit-mcp-server 1.0.8（venv）、mcp-atlassian 0.23.1（venv）、github-mcp-server v2.4.2（SHA256 校验；B1 采纳定版 v2.1.0）、jenkins-mcp-server 1.0.3（npm）
- USER 10001 非 root；tini 入口
