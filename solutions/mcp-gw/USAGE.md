# USAGE —— mcp-gw 接入手册

> 定位：把 mcp-gw（MCP 聚合网关）接入 DSH、Magpie 及各类 MCP 客户端的完整手册。
> 部署与凭证操作细节见 [TESTING.md](TESTING.md)（配置→部署→测试→凭证管理全流程）；
> 本手册聚焦「接入」：URL/stdio 两种接入形态怎么配、怎么验证、出问题怎么查。
> 内容纪律：全部条目来自 round-1~8 实测（镜像内组件/工具清单/键名/错误形态/SSE 流形态均为实证），标注「实测」的字样均有对应验证记录。


## 部署形态（compose 唯一；round-37）

```
make env      # mcp-gw.yaml 同源渲染 compose .env（0600 不入库；PUID/PGID=auto 自动解析宿主数值）
make up       # render certs env → docker compose up -d（唯一部署形态）
```
- .env=生成物非维护文件（模板=mcp-gw.sample.yaml；.env 0600 不入库）。
- 部署 uid=宿主 uid（PUID/PGID=auto 自动解析——容器内进程与宿主挂载权限一致）。

## 接入形态（round-19 拍板 A+B）

| 形态 | URL | 配置文件 | 适用 |
|---|---|---|---|
| Streamable HTTP（唯一形态——MCP 官方新标准） | `http://<LAN-IP>:8888/<station>/<user>/mcp` | `/mcp-config.json` | 全客户端导入即连（LAN 明文=可信环境假设；启用=ports 含 `"8888": 80` → make reload；口撞车由 check/up 预检拦截） |


## 目录

- [① mcp-gw 基本说明](#①-mcp-gw-基本说明)
- [② URL 接入（任意 MCP 客户端通用形态）](#②-url-接入任意-mcp-客户端通用形态)
- [③ 接入 DSH 步骤（stdio 形态）](#③-接入-dsh-步骤stdio-形态)
- [④ 接入 Magpie 等 agent 步骤（stdio 形态）](#④-接入-magpie-等-agent-步骤stdio-形态)
- [⑤ 配置示例](#⑤-配置示例)
- [⑥ FAQ](#⑥-faq)
- [⑦ 凭证管理](#⑦-凭证管理)
- [⑧ 附录：命令速查](#⑧-附录命令速查)

## ① mcp-gw 基本说明

mcp-gw = MCP 聚合网关：一个容器聚合四站 MCP server，对客户端暴露统一的 MCP 接口
（supergateway Streamable HTTP，容器内 8888），免各自装运行时。

### 四站能力概览（镜像内实测）

| 站 | 组件（镜像内版本，实测） | 工具数（tools/list 实测） | 代表工具（只读） | 凭证（容器 env） |
|---|---|---|---|---|
| github | github-mcp-server 2.4.2 | 48 | search_repositories / get_issue / list_* | GITHUB_PERSONAL_ACCESS_TOKEN（可选；空=公共只读子集） |
| jenkins | jenkins-mcp-server 1.0.0 | 12 | getJobs / getBuild / whoAmI | JENKINS_URL + JENKINS_USERNAME + JENKINS_API_TOKEN |
| gerrit | gerrit-mcp-server 1.0.8 | 7 | get_most_recent_cl / get_change_details / list_change_files | GERRIT_URL + GERRIT_USERNAME + GERRIT_HTTP_PASSWORD |
| atlassian | mcp-atlassian 0.25.1 | 96 | confluence_search / jira_search / confluence_get_page | CONFLUENCE_URL + CONFLUENCE_PERSONAL_TOKEN + JIRA_URL + JIRA_PERSONAL_TOKEN |

> 实名口径：gerrit 无 list_projects（用 get_most_recent_cl）；jenkins 工具为 camelCase
> （getJobs 非 get_jobs）；atlassian 0.25.x 为 confluence_* 前缀体系（无 get_confluence_spaces）。

### 访问形态（两种+单端口 HTTP 路径路由（Streamable HTTP 传输））

| 形态 | 路径 | 状态 |
|---|---|---|
| ① gateway 反代（默认） | gateway 按 label 动态发现本容器，反代 `/mcp/*` → 容器 80 HTTP（同网容器名解析） | 部署即生效（label 已内置） |
| ② ports 直连（可选） | sample 取消注释 `ports: ["8888": 80]` → 宿主 8888 → 容器 80 HTTP 入口（1:1 规则特例：宿主 8888=容器 80） | **直连编排已支持**——取消注释 + make up 即生效（实测 http://127.0.0.1:8888/... 全链可达）；默认注释态=零暴露 |

### URL 形态（v3 单端口 HTTP——每用户实例一个接入路径，需求方 2026-12-28 确认）

```
http://<宿主IP>:<宿主口>/<station>/<user>/mcp
```

| <station>/<user> 路径段 | 站 | tools/list 实测（render-stack 渲染实例） |
|---|---|---|
| /github/default | github | 48 工具 |
| /jenkins/<user> | jenkins | 12 工具（每用户一实例） |
| /gerrit/<user> | gerrit | 7 工具（每用户一实例） |
| /atlassian/<user> | atlassian | 96 工具（每用户一实例） |

> 架构（需求方拍板 v3）：services 矩阵渲染 → supervisord（caddy + supergateway 实例×N，
> 实例失败自动重启）+ caddy :80 HTTP（无 TLS 终止）+ 路径路由 + SSE 透传
> （flush_interval -1）。多用户=多实例并存（每实例注入该用户凭证——凭证零出容器）。

## 功能级测试（一条命令全测——round-32）

```
sh tests/mcp-test.sh http://<宿主IP>:8888/<station>/<user>
```
分层输出（每层 PASS/FAIL+耗时+错误原文）：L1 SSE endpoint 捕获 → L2 initialize 握手（协议版本/能力）→ L3 tools/list 全量（工具数）→ L4 代表性工具真实调用（github=search_repositories/jenkins=getJobs/gerrit=get_most_recent_cl/atlassian=confluence_search——按 URL 站段自动分发）+ FUNCTIONAL-OK/FAIL 总结论。
超时调优：`MCP_WAIT=120 sh tests/mcp-test.sh ...`（atlassian 冷启动形态）。

## ② URL 接入（任意 MCP 客户端通用形态——单端口 HTTP 路径路由（Streamable HTTP 传输））

### 2.1 接入 URL 两分支

| 分支 | URL | 适用场景 | 实测状态 |
|---|---|---|---|
| a) ports 映射直连 | `http://<宿主IP>:8888/<station>/<user>/mcp` | 局域网直接接入（1:1 规则特例：宿主 8888=容器 80 HTTP） | **直连编排已支持**——sample 取消注释 ports 行 → make up → 宿主 8888 即 HTTP 入口（实测全链） |
| b) gateway 反代 | `http://<gateway>:<口>/<station>/<user>/mcp`（路径以 gateway 渲染为准） | 零暴露统一入口形态 | gateway route-sync 就绪后形态即此（当前渲染未含 mcp 路由段——如实标注） |

> 当前立即可用替代：同网客户端 `http://mcp-gw:80/<station>/<user>/mcp`（容器名直连）；
> 宿主上经 docker exec 包裹形态见 2.3。

### 2.2 通用接入配置（可直接复制——每用户一条 mcp 条目；type=http=Streamable HTTP）

任意支持 SSE transport 的 MCP 客户端（DSH/Magpie/Cursor 等）——**每站每用户一条
mcpServers 条目，凭证零出容器**（部署侧已按用户注入实例）：

```json
{
  "mcpServers": {
    "mcp-gw-github":    { "url": "http://<宿主IP>:8888/github/<user>/mcp", "type": "http" },
    "mcp-gw-jenkins":   { "url": "http://<宿主IP>:8888/jenkins/<user>/mcp", "type": "http" },
    "mcp-gw-gerrit":    { "url": "http://<宿主IP>:8888/gerrit/<user>/mcp", "type": "http" },
    "mcp-gw-atlassian": { "url": "http://<宿主IP>:8888/atlassian/<user>/mcp", "type": "http" }
  }
}
```

- 同网容器名形态：`http://mcp-gw:80/<station>/<user>/mcp`；
- DSH 配置落点见 [§③](#③-接入-dsh-步骤stdio-形态)；Magpie 见 [§④](#④-接入-magpie-等-agent-步骤stdio-形态)；
- stdio 形态（docker exec 逐站条目）保留 §③④——两种形态互补。

### 2.3 命令行验证（可直接复制，逐条含预期输出）

**a) curl SSE 端点连通（起始事件实测形态）**

```bash
curl -sN --max-time 8 http://127.0.0.1:8888/github/default/mcp
```

预期输出（实测原文）：

```
event: endpoint
data: /message?sessionId=<uuid>
```

**PASS 标准**：出现 `event: endpoint` 行且 data 含 `/message?sessionId=`。

**b/c/d) initialize → tools/list → 真实检索（mcp-test.sh 一条龙）**

```bash
cd solutions/mcp-gw/tests
sh tests/mcp-test.sh http://127.0.0.1:8888/github/default tools/list
sh tests/mcp-test.sh http://127.0.0.1:8888/github/default search_repositories '{"query":"ai-infra mcp","perPage":1}'
```

预期输出（实测形态）：`{"jsonrpc":"2.0","id":2,"result":{"tools":[…]}}`（48 工具）+
检索真实仓库文本；**PASS 标准**：`.result.tools | length == 48` / isError≠true 且文本
不含 login/device 引导。

**e) 逐站路径核验（gerrit/jenkins/atlassian 同形）**

```bash
sh tests/mcp-test.sh http://127.0.0.1:8888/gerrit/alice tools/list
sh tests/mcp-test.sh http://127.0.0.1:8888/jenkins/alice getJobs '{}'
sh tests/mcp-test.sh http://127.0.0.1:8888/atlassian/alice confluence_search '{"query":"type=space","limit":3}'
```

（`<user>` 段=部署配置 services 对应用户名；401=该用户凭证无效——§⑦ 轮换。）

### 2.4 验证核对表

| 命令 | PASS 标准 | 失败排查 |
|---|---|---|
| a) curl SSE | `event: endpoint` + sessionId | 连接拒绝=ports 未打开（注释态属预期）；证书告警=加 -k 或导入信任 |
| b/c) mcp-test initialize/tools/list | L2 PASS 协议版本/L3 工具数/L4 真实调用 | 空=实例未起（docker logs mcp-gw 查 caddy/supergateway 日志） |
| d) search 真实数据 | isError=False + 真实文本 | 设备流引导=github 无 token；401=对应用户凭证失效（§⑦ 轮换） |

## ③ 接入 DSH 步骤（stdio 形态）

> stdio 形态=四站**全部可用**（含 URL 形态未覆盖的 jenkins/gerrit/atlassian）；本节与
> §④ 为 URL 形态的互补（逐站独立条目，round-1~8 全部 L3 验证即此形态）。

DSH 通过 MCP 配置（mcpServers JSON）接入外部 MCP server。mcp-gw 的四站以**独立条目**
接入（每站一个 server，stdio 形态经 `docker exec` 直达容器内进程）。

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
  docker exec 新进程不继承 entrypoint 进程级导出，实测踩坑点）。

### 步骤 3：工具桥发现 + 调用冒烟

1. 重载 DSH MCP 配置（重启会话或刷新 MCP 连接）；
2. 工具桥发现：会话内应出现 `mcp-gw-github` / `mcp-gw-jenkins` / `mcp-gw-gerrit` /
   `mcp-gw-atlassian` 前缀的工具（工具数见 §① 概览表）；
3. 调用冒烟（只读）：

| 站 | 冒烟调用 | 预期 |
|---|---|---|
| github | search_repositories(query="ai-infra mcp", perPage=1) | 真实仓库列表（需容器 env 有 token） |
| jenkins | getJobs() | 真实任务列表 |
| gerrit | get_most_recent_cl(user="<gerrit用户名>") | 真实变更数据（空集=真实无变更） |
| atlassian | confluence_search(query="type=space", limit=3) | 真实空间数据（401=token 失效） |

4. 批量验收：`cd solutions/mcp-gw && bats tests/mcp-gw.bats`（13 用例，含 L3 ⑩-⑬）。

## ④ 接入 Magpie 等 agent 步骤（stdio 形态）

Magpie 及其它 MCP 客户端（Claude Desktop/Cursor 等通用 mcpServers 形态）与 DSH 同构：

### 步骤 1：Magpie provider/agent 形态

在 Magpie 的 MCP 配置（provider/agent 的 mcpServers 段）中，使用与 §③ 步骤 2 **完全相同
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

四站 `<容器内命令…>` 取值见 §③ 步骤 2（gerrit 条目记得带 GERRIT_CONFIG_PATH env）。

### 步骤 3：逐站验证

同 §③ 步骤 3 的冒烟表；或直接跑 bats 13 用例（round-1~8 验收口径）。任何客户端的
连接问题先按 [⑥ FAQ](#⑥-faq) 排查（401 键名对照/两形态不通/TLS 链）。

## ⑤ 配置示例

### 5.1 mcp-gw.yaml 全配置（部署侧唯一源；精简版全文）

```yaml
image: ghcr.io/zeek-zhao/ai-infra/mcp-gw:stable
container_port: 8888
# ports: ["8888:8888"]
puid: auto
pgid: auto
network: ai-infra-net
GITHUB_PERSONAL_ACCESS_TOKEN: ""
JENKINS_URL: https://jenkins.example.com
JENKINS_USER: <USERNAME>
JENKINS_API_TOKEN: <TOKEN>
GERRIT_URL: https://gerrit.example.com
GERRIT_AUTH_TOKEN: <TOKEN>
GERRIT_USERNAME: <USERNAME>
CONFLUENCE_URL: https://confluence.example.com
CONFLUENCE_PERSONAL_TOKEN: <TOKEN>
JIRA_URL: https://jira.example.com
JIRA_PERSONAL_TOKEN: <TOKEN>
```

> 逐项语义/必填性/降级行为注释见 [mcp-gw.sample.yaml](mcp-gw.sample.yaml)（最全配置项版本）。

### 5.2 DSH / Magpie 客户端 JSON

stdio 形态见 §③/§④；URL（Streamable HTTP /mcp）形态见 §②。

### 5.3 反代 vs ports 直连对比

| 维度 | gateway 反代（默认） | ports 直连（可选） |
|---|---|---|
| 宿主端口 | 8000（HTTPS，gateway 终止 TLS） | 8888（1:1） |
| 客户端可达 | 集群内经 gateway 统一入口（`http://<宿主>:8000/mcp/mcp`） | 局域网直接 `http://<宿主>:8888/mcp` |
| 前置 | gateway 部署同网 + route-sync 渲染 mcp 路由段（label 已内置；渲染就绪状态实测见 §②） | 取消注释生效——**直连编排已支持（make up 按 ports 注入 -p 1:1）** |
| 适用 | 统一入口/审计/凭证不出容器 | 局域网内临时直连调试 |

## ⑥ FAQ

### 6.1 401 / 认证失败——键名对照表（全部实测）

| 症状 | 站 | 正确键名/形态 | 常见错法 |
|---|---|---|---|
| search 返回设备流引导（非数据） | github | 容器 env `GITHUB_PERSONAL_ACCESS_TOKEN`（v2.4.2 消费键；`GITHUB_MCP_TOKEN` 非官方键——双键同值注入已兼容） | 只设 GITHUB_MCP_TOKEN；token 过期（401 Bad credentials） |
| 启动即退出提示 Missing variables | jenkins | `JENKINS_URL`+`JENKINS_USERNAME`（或 JENKINS_USER）+`JENKINS_API_TOKEN` | 键名拼错；URL 非 https 形态 |
| get_most_recent_cl 报 host 未配置 | gerrit | 配置文件 host 条目须含 `authentication`（type=http_basic）且字段为 `username`+`auth_token`（探针实证；`password` 字段名无效） | password 字段名；缺 authentication 节 |
| Confluence/Jira 401 | atlassian | `CONFLUENCE_PERSONAL_TOKEN`/`JIRA_PERSONAL_TOKEN`（0.25.1 wheel 实证在册） | token 过期/非 PAT 形态（7 字符值实测 401） |

### 6.2 连接不通——两形态判别

| 形态 | 实测特征 | 处置 |
|---|---|---|
| ① 网络不可达 | curl HTTP 000（0.3s 连接失败；对照可站点 200） | 需求方侧开通网络/换可达地址（gerrit-legato 曾实测此形态，后网络恢复） |
| ② TLS 缺中间链 | curl exit 60（服务端只发叶子证书——缺 Sectigo R36 中间） | 镜像已烘焙链（gerrit-chain.pem）；旧容器运行时注入叶子+AIA 中间链后恢复 |

快速判别：`curl -s -o /dev/null -w '%{http_code}' --max-time 15 <站 URL>`（宿主），
容器内同命令复核——两边对比定位网络/TLS 层。

### 6.3 工具列表空/降级行为

| 站 | 降级形态（实测） | 说明 |
|---|---|---|
| github（无 token） | 工具 48 个照常列出；工具调用返回设备流授权引导（非公开数据） | 公共只读子集=协议可用；真实数据断言需 token |
| jenkins（无凭证） | 进程启动校验失败即退出（提示 Missing required variables） | 配置接线断=握手失败（⑦/⑪ 可定位） |
| gerrit/atlassian | venv 级故障时握手无响应（⑫⑬ 红——镜像内修复已固化，旧镜像才会出现） | 升级到当前 stable 镜像 |
| 任意（畸形 JSON POST） | supergateway 2.7.0 崩溃退出（body-parser 未捕获异常，实测）；**若容器无操作时周期性自灭（反复 Exited(1)）=存在外部并发畸形 POST 源**——排查同时段的测试/探针；恢复=`docker start mcp-gw` 或 `make reload`；根治=升级 supergateway（上游健壮性） |

### 6.4 gerrit TLS（证书链）

镜像已烘焙**叶子+Sectigo R36 中间链**（`docker/mcp-gw/gerrit-chain.pem`；服务端只发
叶子——缺中间链=curl exit 60 实测）。叶子证书 2027-04-20 到期，续期后更新该文件即可
（重建不丢）。

### 6.5 UID（容器内身份）

容器内全部进程以**宿主用户身份**运行（entrypoint 继承式归一：PUID/PGID，auto=宿主
id -u/id -g）——与宿主挂载目录权限天然一致；⑧ 用例持续守护。

### 6.6 超时与重试

- MCP stdio 响应等待：bats 用例经 `MCP_WAIT` 环境变量可调（默认 8 秒）——网络慢站点
  `MCP_WAIT=20 bats tests/mcp-gw.bats --filter '⑫'`；
- SSE 流等待：curl `-N` 会话与轮询 sleep 按需加长（§② 2.3 命令中的 sleep 2/6 可调）；
- 工具调用偶发网络超时：直接重跑该站用例（只读调用幂等）；持续超时按 §6.2 判网络形态。

## ⑦ 凭证管理

### 7.1 获取指引（各站官方口径）

| 站 | 获取方式（通用路径） | 落到 secrets 键 |
|---|---|---|
| github | GitHub → Settings → Developer settings → Personal access tokens（勾选 repo 读权限） | GITHUB_PERSONAL_ACCESS_TOKEN |
| jenkins | Jenkins → 个人 Security → API Token（新增） | JENKINS_URL + JENKINS_USER + JENKINS_API_TOKEN（URL=实例根地址） |
| gerrit | Gerrit → Settings → HTTP Credentials（生成 HTTP 密码） | GERRIT_URL + GERRIT_USERNAME + GERRIT_AUTH_TOKEN |
| confluence / jira | Atlassian Account → Security → API token（Cloud）；Server/DC 为个人设置 PAT | confluence_url + confluence_personal_token；jira_url + jira_personal_token |

### 7.2 轮换与生效保证

1. 编辑 `/home/jenkins/.zeek/.secrets/mcp-gw.yaml` 对应键（仓外，零入库）；
2. `make reload`（容器 env 重读=生效；或重新 `make up` 全链重合成）；
3. 校验：`bats tests/mcp-gw.bats --filter '⑩'`（对应站 L3）。

### 7.3 排查命令

```bash
grep -E '^GITHUB|^JENKINS|^GERRIT|^CONFLUENCE|^JIRA' /home/jenkins/.zeek/.secrets/mcp-gw.yaml | cut -d: -f1   # 键名在场核验（不显值）
grep -cE '_TOKEN=\*\*\*|_PASSWORD=\*\*\*' <(docker logs mcp-gw 2>&1)                                    # 启动日志掩码核验（直连形态无日志落盘文件）
bats solutions/mcp-gw/tests/mcp-gw.bats --filter '⑨'                                                     # 接线核验
```

## ⑧ 附录：命令速查

### make 全目标（solutions/mcp-gw/）

```bash
make up     # 部署（直连 docker run；PROBE 就绪探针；凭证 -e 注入零落盘）
make check  # preflight+部署
make reload # 凭证/配置热生效
make logs   # 容器日志
make down   # 移除容器（按名过滤）
make config # 生成 sample 副本
make certs  # gerrit 出站 CA 链同步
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
docker logs --tail 50 mcp-gw                   # 部署/运行日志（直连形态零文件落盘）
docker logs --tail 50 mcp-gw                   # 部署/运行日志（直连形态零文件落盘）
docker exec mcp-gw sh -c 'curl -s http://127.0.0.1:8888/ -o /dev/null -w \"探针 %{http_code}\n\"'   # 服务探针
```

---

# 验收与测试（原 TESTING.md 合并——round-44）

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

**逐站可复制冒烟命令**（mcp-test.sh 两阶段调用器——v3 单端口 HTTP 路径路由，
每用户一个接入 URL；Streamable HTTP 形态——MCP 官方新标准；mcp-test 双传输自动识别）：

```bash
cd solutions/mcp-gw/tests
sh tests/mcp-test.sh http://127.0.0.1:8888/github/default tools/list                                # github 工具清单（48）
sh tests/mcp-test.sh http://127.0.0.1:8888/github/default search_repositories '{"query":"ai-infra mcp","perPage":1}'   # github 真实检索
sh tests/mcp-test.sh http://127.0.0.1:8888/jenkins/alice getJobs '{}'                               # jenkins 真实任务（<user>=部署配置用户）
sh tests/mcp-test.sh http://127.0.0.1:8888/gerrit/alice get_most_recent_cl '{"user":"alice"}'       # gerrit 真实变更
sh tests/mcp-test.sh http://127.0.0.1:8888/atlassian/alice confluence_search '{"query":"type=space","limit":3}'   # confluence 真实空间（token 须有效）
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

### round-19 新增用例
- ⑱ HTTP 直连形态：:80 零 TLS SSE endpoint + mcp-config.json 服务（round-22 起单文件形态）
- ⑲ 证书 SAN：部署 LAN IP 在证书 SAN（openssl 断言）
- ⑰ 单配置纯 JSON：mcp-config.json=HTTP 形态（顶层键=mcpServers only+8888 URL；round-20 _access 移除+round-22 双文件退役）
- ⑩-⑬ L3 带 SSE-FAIL 一次重试容错（supergateway 2.7.0 body-parser 慢性崩溃窗口——autorestart 拉起后恢复）

### round-23 注记（需求方拍板 c-1）
- **验收主链路=⑩-⑬ SSE 路径路由 L3（真实数据）**；⑥ stdio 握手=诊断形态（atlassian 0.25.1
  冷启动 30-60s+方差），**接受红**——功能面由 ⑬ sse L3 绿证成；预热/MCP_WAIT 120s 已落地。
- supergateway 4.5.0 升级（round-23 a★）后：崩溃窗口消除验证=部署后各实例日志 error 计数
  对比升级前（升级前基线：github 8/gerrit 11/caddy 27/atlassian 3）。

