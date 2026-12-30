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
（不落盘，零入库红线更强）；部署结果=PROBE 就绪探针（90s 轮询容器内 8889）+
终端摘要；容器日志=`make logs`。

**生效保证**：改凭证/配置后 `make reload`（=重新 `make up` 全链重建，容器 env 重读）；
排查：`docker exec mcp-gw env | grep -c 键名`（在场核验，不显值）。

## 4 测试

**一键全量（13 用例含 L3 真实调用）**：
```bash
cd solutions/mcp-gw && bats tests/mcp-gw.bats
# 新版 bats（可选）：BATS_BIN=$HOME/.local/bin/bats bats --tap tests/mcp-gw.bats
```

**逐站可复制冒烟命令**（mcp-test.sh 两阶段调用器——v3 单端口 HTTP 路径路由，
每用户一个接入 URL；Streamable HTTP 形态——MCP 官方新标准；mcp-test 双传输自动识别）：

```bash
cd solutions/mcp-gw/tests
sh tests/mcp-test.sh http://127.0.0.1:8889/github/default tools/list                                # github 工具清单（48）
sh tests/mcp-test.sh http://127.0.0.1:8889/github/default search_repositories '{"query":"ai-infra mcp","perPage":1}'   # github 真实检索
sh tests/mcp-test.sh http://127.0.0.1:8889/jenkins/alice getJobs '{}'                               # jenkins 真实任务（<user>=部署配置用户）
sh tests/mcp-test.sh http://127.0.0.1:8889/gerrit/alice get_most_recent_cl '{"user":"alice"}'       # gerrit 真实变更
sh tests/mcp-test.sh http://127.0.0.1:8889/atlassian/alice confluence_search '{"query":"type=space","limit":3}'   # confluence 真实空间（token 须有效）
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

- 默认：经 **gateway /mcp 反代**访问（容器内 8889，同网容器名解析；宿主不直连）
- 局域网直连（可选）：sample `ports` 取消注释 `# ports: ["8889:8889"]` → 1:1 直映射
  （直连编排已支持——make up 按 ports 注入 -p，宿主 8889 即监听）

## 7 附注

- gerrit TLS：镜像已烘焙证书链（`docker/mcp-gw/gerrit-chain.pem`，叶子 2027-04-20
  到期——续期后更新该文件即可，重建不丢）
- 实名口径（与拍板原文的差异均已实证修正）：gerrit=`get_most_recent_cl`+stdio 位置
  参数+auth_token 字段；jenkins=`getJobs`；atlassian 0.25.1=`confluence_search`；
  github 消费键=`GITHUB_PERSONAL_ACCESS_TOKEN`（v2.4.2）

### round-19 新增用例
- ⑱ HTTP 直连形态：:80 零 TLS SSE endpoint + mcp-config.json 服务（round-22 起单文件形态）
- ⑲ 证书 SAN：部署 LAN IP 在证书 SAN（openssl 断言）
- ⑰ 单配置纯 JSON：mcp-config.json=HTTP 形态（顶层键=mcpServers only+8889 URL；round-20 _access 移除+round-22 双文件退役）
- ⑩-⑬ L3 带 SSE-FAIL 一次重试容错（supergateway 2.7.0 body-parser 慢性崩溃窗口——autorestart 拉起后恢复）

### round-23 注记（需求方拍板 c-1）
- **验收主链路=⑩-⑬ SSE 路径路由 L3（真实数据）**；⑥ stdio 握手=诊断形态（atlassian 0.25.1
  冷启动 30-60s+方差），**接受红**——功能面由 ⑬ sse L3 绿证成；预热/MCP_WAIT 120s 已落地。
- supergateway 4.5.0 升级（round-23 a★）后：崩溃窗口消除验证=部署后各实例日志 error 计数
  对比升级前（升级前基线：github 8/gerrit 11/caddy 27/atlassian 3）。
