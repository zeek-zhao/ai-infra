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
| github_mcp_token | github | 否 | 空=公共只读子集；真实检索数据需有效 token |
| jenkins_url / jenkins_username / jenkins_api_token | jenkins | 是 | getJobs 等真实调用依赖 |
| gerrit_url / gerrit_username / gerrit_http_password | gerrit | 否 | url 经 entrypoint 生成官方配置；http_password 即 auth_token |
| confluence_url / confluence_personal_token | confluence | 是 | token 须有效 PAT（无效则 L3 401） |
| jira_url / jira_personal_token | jira | 是 | 同上 |

## 3 部署

```bash
make up       # 部署（输出精简：结果/入口/测试指引；全过程日志 output/deploy.log）
make check    # 同 up 且强制 preflight
make reload   # 凭证/配置改后热生效（容器 env 重读）
make logs     # 容器日志
make down     # 移除容器（output/ 产出保留）
```

输出收敛（拍板 5b）：`report.md`（部署报告，表格可读）/ `deploy.log`（全过程日志）/
`certs/` / `state/` / `config.yaml`(0600) 统一落 **solutions/mcp-gw/output/**（不入库）。

**生效保证**：改凭证/配置后 `make reload`（或重新 `make up`）——render-input 与
answers 全链重合成、容器重启重读 env（deploy -e 重新传导）；排查：`grep 键名
output/mcp-gw/config.yaml`（值已按需掩码核对存在性即可）。

## 4 测试

**一键全量（13 用例含 L3 真实调用）**：
```bash
cd solutions/mcp-gw && bats tests/mcp-gw.bats
# 新版 bats（可选）：BATS_BIN=$HOME/.local/bin/bats bats --tap tests/mcp-gw.bats
```

**逐站可复制冒烟命令**（REQUEST 行见 TESTING.md 附注；stdin 保持 8 秒收响应）：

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
  mcp-gw.yaml 被 .gitignore 拦截；落盘链路（render-input/answers/config）全 0600
- 轮换：改 secrets 对应键 → `make reload` → 容器 env 重读即生效（生效保证见 §3）
- 校验：`bats tests/mcp-gw.bats` ⑨（接线在场）+ ⑩-⑬（逐站真实调用）
- 注意：gerrit 站 `gerrit_http_password` 即官方 http_basic 的 auth_token 字段

## 6 访问入口

- 默认：经 **gateway /mcp 反代**访问（容器内 8888，同网容器名解析；宿主不直连）
- 局域网直连（可选）：sample `ports` 取消注释 `# ports: ["8888:8888"]` → 1:1 直映射
  （生效需部署编排扩展——拍板在案；未生效前宿主端口不监听属预期）

## 7 附注

- gerrit TLS：镜像已烘焙证书链（`docker/mcp-gw/gerrit-chain.pem`，叶子 2027-04-20
  到期——续期后更新该文件即可，重建不丢）
- 实名口径（与拍板原文的差异均已实证修正）：gerrit=`get_most_recent_cl`+stdio 位置
  参数+auth_token 字段；jenkins=`getJobs`；atlassian 0.25.1=`confluence_search`；
  github 消费键=`GITHUB_PERSONAL_ACCESS_TOKEN`（v2.4.2）
