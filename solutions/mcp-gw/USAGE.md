# USAGE —— mcp-gw 接入手册

> 定位：把 mcp-gw（MCP 聚合网关）接入 DSH、Magpie 及各类 MCP 客户端的完整手册。
> 部署与凭证操作细节见 [TESTING.md](TESTING.md)（配置→部署→测试→凭证管理全流程）；
> 本手册聚焦「接入」：客户端怎么配、怎么验证、出问题怎么查。
> 内容纪律：全部条目来自 round-1~8 实测（镜像内组件/工具清单/键名/错误形态均为实证），标注「实测」的字样均有对应验证记录。

## 目录

- [① mcp-gw 基本说明](#①-mcp-gw-基本说明)
- [② 接入 DSH 步骤](#②-接入-dsh-步骤)
- [③ 接入 Magpie 等 agent 步骤](#③-接入-magpie-等-agent-步骤)
- [④ 配置示例](#④-配置示例)
- [⑤ FAQ](#⑤-faq)
- [⑥ 凭证管理](#⑥-凭证管理)
- [⑦ 附录：命令速查](#⑦-附录命令速查)

## ① mcp-gw 基本说明

mcp-gw = MCP 聚合网关：一个容器聚合四站 MCP server，对客户端暴露统一的 MCP 接口
（supergateway sse，容器内 8888），免各自装运行时。

### 四站能力概览（镜像内实测）

| 站 | 组件（镜像内版本，实测） | 工具数（tools/list 实测） | 代表工具（只读） | 凭证（容器 env） |
|---|---|---|---|---|
| github | github-mcp-server 2.4.2 | 48 | search_repositories / get_issue / list_* | GITHUB_PERSONAL_ACCESS_TOKEN（可选；空=公共只读子集） |
| jenkins | jenkins-mcp-server 1.0.0 | 12 | getJobs / getBuild / whoAmI | JENKINS_URL + JENKINS_USERNAME + JENKINS_API_TOKEN |
| gerrit | gerrit-mcp-server 1.0.8 | 7 | get_most_recent_cl / get_change_details / list_change_files | GERRIT_URL + GERRIT_USERNAME + GERRIT_HTTP_PASSWORD |
| atlassian | mcp-atlassian 0.25.1 | 96 | confluence_search / jira_search / confluence_get_page | CONFLUENCE_URL + CONFLUENCE_PERSONAL_TOKEN + JIRA_URL + JIRA_PERSONAL_TOKEN |

> 实名口径：gerrit 无 list_projects（用 get_most_recent_cl）；jenkins 工具为 camelCase
> （getJobs 非 get_jobs）；atlassian 0.25.x 为 confluence_* 前缀体系（无 get_confluence_spaces）。

### 访问形态（两种）

| 形态 | 路径 | 状态 |
|---|---|---|
| ① gateway 反代（默认） | gateway 按 label 动态发现本容器，反代 `/mcp/*` → 容器 8888（同网容器名解析） | 部署即生效（label 已内置） |
| ② ports 直连（可选） | sample 取消注释 `# ports: ["8888:8888"]` → 1:1 直映射（内外端口一致，局域网直接用） | **生效需部署编排扩展（拍板在案）**——未生效前宿主不监听属预期 |

## ② 接入 DSH 步骤

DSH 通过 MCP 配置（mcpServers JSON）接入外部 MCP server。mcp-gw 的四站以**独立条目**
接入（每站一个 server，stdio 形态经 `docker exec` 直达容器内进程——round-1~8 全部 L3
验证即此形态）。

### 步骤 1：部署 mcp-gw（若未部署）

```bash
cd <仓库>/solutions/mcp-gw
make up CONFIG_YAML=/home/jenkins/.zeek/.secrets/mcp-gw.yaml   # 外部凭证直读（推荐）
# 或：make config → 填 mcp-gw.yaml → make up
```

### 步骤 2：DSH mcpServers 配置落点

在 DSH 的 MCP 配置（mcpServers JSON 所在文件，随部署形态：全局设置或项目级配置）追加：

```json
{
  "mcpServers": {
    "mcp-gw-github": {
      "command": "docker",
      "args": ["exec", "-i", "mcp-gw", "github-mcp-server", "stdio"]
    },
    "mcp-gw-jenkins": {
      "command": "docker",
      "args": ["exec", "-i", "mcp-gw", "jenkins-mcp"]
    },
    "mcp-gw-gerrit": {
      "command": "docker",
      "args": ["exec", "-i", "-e", "GERRIT_CONFIG_PATH=/home/mcp/gerrit-config.json",
               "mcp-gw", "/opt/gerrit-mcp/bin/gerrit-mcp-server", "stdio"]
    },
    "mcp-gw-atlassian": {
      "command": "docker",
      "args": ["exec", "-i", "mcp-gw", "/opt/atlassian-mcp/bin/mcp-atlassian"]
    }
  }
}
```

说明：
- 凭证经容器 env 注入（部署接线完成），客户端无需携带任何密钥——**凭证零出容器**；
- gerrit 条目须带 `GERRIT_CONFIG_PATH`（entrypoint 生成的官方配置文件路径——
  docker exec 新进程不继承 entrypoint 进程级导出，实测踩坑点）；
- sse/URL 形态（如 `{"url": "http://<宿主>:8888/sse"}` 或 gateway `https://<gateway>/mcp/sse`）：
  需 §1「ports 直连生效」或 gateway 反代路径就绪——路径以 gateway 渲染产物为准，当前
  默认部署形态请用 stdio。

### 步骤 3：工具桥发现 + 调用冒烟

1. 重载 DSH MCP 配置（重启会话或刷新 MCP 连接）；
2. 工具桥发现：会话内应出现 `mcp-gw-github` / `mcp-gw-jenkins` / `mcp-gw-gerrit` /
   `mcp-gw-atlassian` 前缀的工具（工具数见 §1 概览表）；
3. 调用冒烟（只读）：

| 站 | 冒烟调用 | 预期 |
|---|---|---|
| github | search_repositories(query="ai-infra mcp", perPage=1) | 真实仓库列表（需容器 env 有 token） |
| jenkins | getJobs() | 真实任务列表 |
| gerrit | get_most_recent_cl(user="<gerrit用户名>") | 真实变更数据（空集=真实无变更） |
| atlassian | confluence_search(query="type=space", limit=3) | 真实空间数据（401=token 失效） |

4. 批量验收：`cd solutions/mcp-gw && bats tests/mcp-gw.bats`（13 用例，含 L3 ⑩-⑬）。

## ③ 接入 Magpie 等 agent 步骤

Magpie 及其它 MCP 客户端（Claude Desktop/Cursor 等通用 mcpServers 形态）与 DSH 同构：

### 步骤 1：Magpie provider/agent 形态

在 Magpie 的 MCP 配置（provider/agent 的 mcpServers 段）中，使用与 §2 步骤 2 **完全相同
的四站 JSON**（stdio 形态逐站条目）——通用 MCP 客户端均以 command+args 描述 stdio
server，无需 Magpie 专属字段。

### 步骤 2：通用 MCP 客户端 JSON（模板）

```json
{
  "mcpServers": {
    "<站名>": {
      "command": "docker",
      "args": ["exec", "-i", "mcp-gw", "<容器内命令…>"],
      "env": { "<可选透传 env 名>": "<值>" }
    }
  }
}
```

四站 `<容器内命令…>` 取值见 §2 步骤 2（gerrit 条目记得带 GERRIT_CONFIG_PATH env）。

### 步骤 3：逐站验证

同 §2 步骤 3 的冒烟表；或直接跑 bats 13 用例（round-1~8 验收口径）。任何客户端的
连接问题先按 [⑤ FAQ](#⑤-faq) 排查（401 键名对照/两形态不通/TLS 链）。

## ④ 配置示例

### 4.1 mcp-gw.yaml 全配置（部署侧唯一源；精简版全文）

```yaml
image: ghcr.io/zeek-zhao/ai-infra/mcp-gw:stable
container_port: 8888
# ports: ["8888:8888"]
puid: auto
pgid: auto
network: ai-infra-net
services:
  github_mcp_token: ""
  jenkins_url: https://jenkins.example.com
  jenkins_username: <USERNAME>
  jenkins_api_token: <TOKEN>
  gerrit_url: https://gerrit.example.com
  gerrit_username: <USERNAME>
  gerrit_http_password: <TOKEN>
  confluence_url: https://confluence.example.com
  confluence_personal_token: <TOKEN>
  jira_url: https://jira.example.com
  jira_personal_token: <TOKEN>
```

> 逐项语义/必填性/降级行为注释见 [mcp-gw.sample.yaml](mcp-gw.sample.yaml)（最全配置项版本）。

### 4.2 DSH / Magpie 客户端 JSON

见 §2 步骤 2（四站条目 JSON——通用形态，两客户端同构）。

### 4.3 反代 vs ports 直连对比

| 维度 | gateway 反代（默认） | ports 直连（可选） |
|---|---|---|
| 宿主端口 | 不监听（零暴露） | 8888（1:1） |
| 客户端可达 | 集群内经 gateway 统一入口（HTTPS/TLS 由 gateway 终止） | 局域网直接 http://<宿主>:8888 |
| 前置 | gateway 部署在同网（label 动态发现，部署即生效） | 取消注释生效——**需部署编排扩展（拍板在案）** |
| 适用 | 统一入口/审计/凭证不出容器 | 局域网内临时直连调试 |

## ⑤ FAQ

### 5.1 401 / 认证失败——键名对照表（全部实测）

| 症状 | 站 | 正确键名/形态 | 常见错法 |
|---|---|---|---|
| search 返回设备流引导（非数据） | github | 容器 env `GITHUB_PERSONAL_ACCESS_TOKEN`（v2.4.2 消费键；`GITHUB_MCP_TOKEN` 非官方键——双键同值注入已兼容） | 只设 GITHUB_MCP_TOKEN；token 过期（401 Bad credentials） |
| 启动即退出提示 Missing variables | jenkins | `JENKINS_URL`+`JENKINS_USERNAME`（或 JENKINS_USER）+`JENKINS_API_TOKEN` | 键名拼错；URL 非 https 形态 |
| get_most_recent_cl 报 host 未配置 | gerrit | 配置文件 host 条目须含 `authentication`（type=http_basic）且字段为 `username`+`auth_token`（探针实证；`password` 字段名无效） | password 字段名；缺 authentication 节 |
| Confluence/Jira 401 | atlassian | `CONFLUENCE_PERSONAL_TOKEN`/`JIRA_PERSONAL_TOKEN`（0.25.1 wheel 实证在册） | token 过期/非 PAT 形态（7 字符值实测 401） |

### 5.2 连接不通——两形态判别

| 形态 | 实测特征 | 处置 |
|---|---|---|
| ① 网络不可达 | curl HTTP 000（0.3s 连接失败；对照可站点 200） | 需求方侧开通网络/换可达地址（gerrit-legato 曾实测此形态，后网络恢复） |
| ② TLS 缺中间链 | curl exit 60（服务端只发叶子证书——缺 Sectigo R36 中间） | 镜像已烘焙链（gerrit-chain.pem）；旧容器运行时注入叶子+AIA 中间链后恢复 |

快速判别：`curl -s -o /dev/null -w '%{http_code}' --max-time 15 <站 URL>`（宿主），
容器内同命令复核——两边对比定位网络/TLS 层。

### 5.3 工具列表空/降级行为

| 站 | 降级形态（实测） | 说明 |
|---|---|---|
| github（无 token） | 工具 48 个照常列出；工具调用返回设备流授权引导（非公开数据） | 公共只读子集=协议可用；真实数据断言需 token |
| jenkins（无凭证） | 进程启动校验失败即退出（提示 Missing required variables） | 配置接线断=握手失败（⑦/⑪ 可定位） |
| gerrit/atlassian | venv 级故障时握手无响应（⑫⑬ 红——镜像内修复已固化，旧镜像才会出现） | 升级到当前 stable 镜像 |

### 5.4 gerrit TLS（证书链）

镜像已烘焙**叶子+Sectigo R36 中间链**（`docker/mcp-gw/gerrit-chain.pem`；服务端只发
叶子——缺中间链=curl exit 60 实测）。叶子证书 2027-04-20 到期，续期后更新该文件即可
（重建不丢）。

### 5.5 UID（容器内身份）

容器内全部进程以**宿主用户身份**运行（entrypoint 继承式归一：PUID/PGID，auto=宿主
id -u/id -g）——与宿主挂载目录权限天然一致；⑧ 用例持续守护。

### 5.6 超时与重试

- MCP stdio 响应等待：bats 用例经 `MCP_WAIT` 环境变量可调（默认 8 秒）——网络慢站点
  `MCP_WAIT=20 bats tests/mcp-gw.bats --filter '⑫'`；
- 工具调用偶发网络超时：直接重跑该站用例（只读调用幂等）；持续超时按 §5.2 判网络形态。

## ⑥ 凭证管理

### 6.1 获取指引（各站官方口径）

| 站 | 获取方式（通用路径） | 落到 secrets 键 |
|---|---|---|
| github | GitHub → Settings → Developer settings → Personal access tokens（勾选 repo 读权限） | github_mcp_token |
| jenkins | Jenkins → 个人 Security → API Token（新增） | jenkins_username + jenkins_api_token（URL=实例根地址） |
| gerrit | Gerrit → Settings → HTTP Credentials（生成 HTTP 密码） | gerrit_url + gerrit_username + gerrit_http_password |
| confluence / jira | Atlassian Account → Security → API token（Cloud）；Server/DC 为个人设置 PAT | confluence_url + confluence_personal_token；jira_url + jira_personal_token |

### 6.2 轮换与生效保证

1. 编辑 `/home/jenkins/.zeek/.secrets/mcp-gw.yaml` 对应键（仓外，零入库）；
2. `make reload`（容器 env 重读=生效；或重新 `make up` 全链重合成）；
3. 校验：`bats tests/mcp-gw.bats --filter '⑩'`（对应站 L3）。

### 6.3 排查命令

```bash
grep -E '^GITHUB|^JENKINS|^GERRIT|^CONFLUENCE|^JIRA' /home/jenkins/.zeek/.secrets/mcp-gw.yaml | cut -d: -f1   # 键名在场核验（不显值）
grep -cE '^GITHUB_MCP_TOKEN=\*\*\*|_TOKEN=\*\*\*' solutions/mcp-gw/output/deploy.log                            # 日志掩码核验
bats solutions/mcp-gw/tests/mcp-gw.bats --filter '⑨'                                                            # 接线核验
```

## ⑦ 附录：命令速查

### make 全目标（solutions/mcp-gw/）

```bash
make up     # 部署（精简输出；产出收敛 output/）
make check  # preflight+部署
make reload # 凭证/配置热生效
make logs   # 容器日志
make down   # 移除容器（output/ 保留）
make config # 生成 sample 副本
make certs  # 自签证书生成
```

### bats 逐站

```bash
cd solutions/mcp-gw
bats tests/mcp-gw.bats                    # 13 用例全量
bats tests/mcp-gw.bats --filter '⑩'       # github L3
bats tests/mcp-gw.bats --filter '⑪'       # jenkins L3
bats tests/mcp-gw.bats --filter '⑫'       # gerrit L3
bats tests/mcp-gw.bats --filter '⑬'       # atlassian L3
MCP_WAIT=20 bats tests/mcp-gw.bats --filter '⑫'   # 慢网络加长等待
```

### 日志排查

```bash
tail -20 output/deploy.log                     # 部署全过程（凭证已掩码）
grep -E 'PASS|FAIL' output/report.md           # 部署报告 verdict
grep -m1 'summary' output/report.md            # 一行结论
docker logs --tail 50 mcp-gw                   # 容器运行日志（supergateway/四站）
```
