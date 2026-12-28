# TESTING —— mcp-gw 使用与验收指引（把服务给别人用的全流程手册）

> 流程：**配置 → 部署 → 测试 → 凭证管理**。命令均在仓库根（本文件所在方案目录）执行；
> 前置：docker 可用、ghcr 可匿名拉取（镜像公开）、gateway 可选（反代入口）。

## 1 前置一览

| 项 | 要求 |
|---|---|
| docker | 可用（部署与 exec） |
| 镜像 | ghcr.io/zeek-zhao/ai-infra/mcp-gw:stable（公开，匿名可拉） |
| 凭证 | `/home/jenkins/.zeek/.secrets/mcp-gw.yaml`（仓外用户管理，零入库）或方案内 mcp-gw.yaml（gitignore 拦截） |
| bats/jq | 宿主运行验收用（BATS_BIN 可指定新版 bats） |

## 2 配置（两种形态，二选一）

**形态 A（推荐，凭证零落盘）**：外部路径直读
```bash
make up CONFIG_YAML=/home/jenkins/.zeek/.secrets/mcp-gw.yaml
```

**形态 B（方案内副本）**：
```bash
make config                                # = cp mcp-gw.sample.yaml mcp-gw.yaml
# 编辑 mcp-gw.yaml 填写 services.* 凭证（gitignore 已拦截不入库）
make up
```

### 配置键速查（services.*）

| 键 | 站 | 必填 | 说明 |
|---|---|---|---|
| GITHUB_PERSONAL_ACCESS_TOKEN | github | 否 | 空=公共只读子集；真实检索数据需有效 token（别名 GITHUB_MCP_TOKEN 同值注入） |
| JENKINS_URL / JENKINS_USER / JENKINS_API_TOKEN | jenkins | 是 | getJobs 等真实调用依赖（别名 JENKINS_USERNAME 同值注入） |
| GERRIT_URL / GERRIT_USERNAME / GERRIT_AUTH_TOKEN | gerrit | 否 | URL 经 entrypoint 生成官方配置；AUTH_TOKEN 即 http_basic auth_token（别名 GERRIT_HTTP_PASSWORD 同值注入） |
| CONFLUENCE_URL / CONFLUENCE_PERSONAL_TOKEN | confluence | 是 | token 须有效 PAT（无效则 L3 401） |
| JIRA_URL / JIRA_PERSONAL_TOKEN | jira | 是 | 同上 |

## 3 部署

```bash
make up       # 部署（直连 docker run；PROBE 就绪探针；凭证经 -e 注入零落盘）
make check    # 预检（docker/yaml/镜像/ports 形态/network）
make reload   # 凭证/配置改后热生效（=重新 make up 全链重建）
make logs     # 容器日志
make down     # 移除容器
```

输出（直连 docker run 形态）：**零部署态文件落盘**——凭证经 -e 直接注入容器 env
（不落盘，零入库红线更强）；部署结果=PROBE 就绪探针（90s 轮询容器内 8888）+
终端摘要；容器日志=`make logs`。

**生效保证**：改凭证/配置后 `make reload`（=重新 `make up` 全链重建，容器 env 重读）；
排查：`docker exec mcp-gw env | grep -c 键名`（在场核验，不显值）。

## 4 测试

**一键全量（13 用例含 L3 真实调用）**：
```bash
cd solutions/mcp-gw && bats tests/mcp-gw.bats
# 新版 bats（可选）：BATS_BIN=$HOME/.local/bin/bats bats --tap tests/mcp-gw.bats
```

**逐站可复制冒烟命令**（sse-call.sh 两阶段调用器——四站 sse 端点 8888 github/8890 gerrit/8891 atlassian/8892 jenkins）：

```bash
cd solutions/mcp-gw/tests
CONTAINER=mcp-gw sh sse-call.sh 8888 tools/list                                # github 工具清单（48）
CONTAINER=mcp-gw sh sse-call.sh 8888 search_repositories '{"query":"ai-infra mcp","perPage":1}'   # github 真实检索
CONTAINER=mcp-gw sh sse-call.sh 8892 tools/list                                # jenkins 工具清单（12）
CONTAINER=mcp-gw sh sse-call.sh 8892 getJobs '{}'                              # jenkins 真实任务
CONTAINER=mcp-gw sh sse-call.sh 8890 get_most_recent_cl '{"user":"你的gerrit用户名"}'   # gerrit 真实变更
CONTAINER=mcp-gw sh sse-call.sh 8891 confluence_search '{"query":"type=space","limit":3}'   # confluence 真实空间（token 须有效）
```

**stdio 形态（互补；无需端口暴露立即可用）**：

```bash
# github（真实公开仓检索）
( printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"t","version":"0"}}}' '{"jsonrpc":"2.0","method":"notifications/initialized"}' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"search_repositories","arguments":{"query":"ai-infra mcp","perPage":1}}}'; sleep 8 ) | docker exec -i mcp-gw github-mcp-server stdio 2>/dev/null | tail -1

# jenkins（真实任务列表；凭证经容器 env）
( printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"t","version":"0"}}}' '{"jsonrpc":"2.0","method":"notifications/initialized"}' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"getJobs","arguments":{}}}'; sleep 8 ) | docker exec -i mcp-gw jenkins-mcp 2>/dev/null | tail -1

# gerrit（真实变更查询；配置文件=entrypoint 由 services.gerrit_url 生成）
( printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"t","version":"0"}}}' '{"jsonrpc":"2.0","method":"notifications/initialized"}' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_most_recent_cl","arguments":{"user":"你的gerrit用户名"}}}'; sleep 10 ) | docker exec -i -e GERRIT_CONFIG_PATH=/home/mcp/gerrit-config.json mcp-gw /opt/gerrit-mcp/bin/gerrit-mcp-server stdio 2>/dev/null | tail -1

# atlassian（真实空间检索；token 须有效——401=token 失效）
( printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"t","version":"0"}}}' '{"jsonrpc":"2.0","method":"notifications/initialized"}' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"confluence_search","arguments":{"query":"type=space","limit":3}}}'; sleep 12 ) | docker exec -i mcp-gw /opt/atlassian-mcp/bin/mcp-atlassian 2>/dev/null | tail -1
```

**BDD 场景（可选）**：`BATS_BIN=$HOME/.local/bin/bats ./features/run.sh mcp`

## 5 凭证管理

- 唯一事实源=`/home/jenkins/.zeek/.secrets/mcp-gw.yaml`（仓外，零入库）；方案内
  mcp-gw.yaml 被 .gitignore 拦截；直连 docker run 形态凭证经 -e 注入容器 env——
  **零落盘**（无 answers/中间文件）
- 轮换：改 secrets 对应键 → `make reload`（=重建容器重读 env）→ 校验
- 校验：`bats tests/mcp-gw.bats` ⑨（接线在场）+ ⑩-⑬（逐站真实调用）
- 注意：gerrit 站 `GERRIT_AUTH_TOKEN` 即官方 http_basic 的 auth_token 字段
  （make up 同值注入 GERRIT_HTTP_PASSWORD 别名——镜像内 entrypoint 双名兼容）

## 6 访问入口

- 默认：经 **gateway /mcp 反代**访问（容器内 8888，同网容器名解析；宿主不直连）
- 局域网直连（可选）：sample `ports` 取消注释 `# ports: ["8888:8888"]` → 1:1 直映射
  （直连编排已支持——make up 按 ports 注入 -p，宿主 8888 即监听）

## 7 附注

- gerrit TLS：镜像已烘焙证书链（`docker/mcp-gw/gerrit-chain.pem`，叶子 2027-04-20
  到期——续期后更新该文件即可，重建不丢）
- 实名口径（与拍板原文的差异均已实证修正）：gerrit=`get_most_recent_cl`+stdio 位置
  参数+auth_token 字段；jenkins=`getJobs`；atlassian 0.25.1=`confluence_search`；
  github 消费键=`GITHUB_PERSONAL_ACCESS_TOKEN`（v2.4.2）
