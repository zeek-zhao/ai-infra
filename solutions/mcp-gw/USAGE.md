# USAGE —— mcp-gw 接入手册

> 定位：把 mcp-gw（MCP 聚合网关）接入 DSH、Magpie 及各类 MCP 客户端的完整手册。
> 部署与凭证操作细节见 [TESTING.md](TESTING.md)（配置→部署→测试→凭证管理全流程）；
> 本手册聚焦「接入」：URL/stdio 两种接入形态怎么配、怎么验证、出问题怎么查。
> 内容纪律：全部条目来自 round-1~8 实测（镜像内组件/工具清单/键名/错误形态/SSE 流形态均为实证），标注「实测」的字样均有对应验证记录。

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

### 访问形态（两种+四站 sse 端点）

| 形态 | 路径 | 状态 |
|---|---|---|
| ① gateway 反代（默认） | gateway 按 label 动态发现本容器，反代 `/mcp/*` → 容器 8888（同网容器名解析） | 部署即生效（label 已内置） |
| ② ports 直连（可选） | sample 取消注释 `# ports: ["8888:8888", "8890:8890", "8891:8891", "8892:8892"]` → 四站 sse 端点 1:1 直映射（局域网直接用——直连编排已支持，实测宿主 8888 SSE 可达） | 取消注释 + make up 即生效；默认注释态=零暴露 |

### 四站 sse 端点表（supervisor 四程序编排——每站一个 sse 端点；需求方 2026-12-28 拍板）

| 端点 | 站 | 容器内 URL（同网容器名形态） | tools/list 实测 |
|---|---|---|---|
| 8888 | github | http://mcp-gw:8888/sse | 48 工具 |
| 8890 | gerrit | http://mcp-gw:8890/sse | 7 工具 |
| 8891 | atlassian | http://mcp-gw:8891/sse | 96 工具 |
| 8892 | jenkins | http://mcp-gw:8892/sse | 12 工具 |

> 宿主直连=ports 取消注释后 `http://<宿主IP>:<端口>/sse`；经 gateway 反代=/mcp/* 前缀
> 形态（路径以 gateway 渲染为准）。选型记录：supergateway 单 --stdio 限制下，多端口比
> 单端口多路径直观稳定（需求方确认）。

## ② URL 接入（任意 MCP 客户端通用形态）

### 2.1 URL 形态两分支

| 分支 | URL | 适用场景 | 实测状态 |
|---|---|---|---|
| a) ports 映射直连 | `http://<宿主IP>:8888/sse` | 局域网临时直连调试（1:1，内外端口一致） | **直连编排已支持**——sample 取消注释 `ports` 行 → make up 即监听宿主 8888（实测 SSE 事件流可达）；同网容器名 `http://mcp-gw:8888/sse` 亦可 |
| b) gateway 反代 | `https://<宿主IP>:8000/mcp/sse` | 零暴露默认形态（统一入口；TLS 由 gateway 终止） | gateway 8000 实测=**HTTPS**（需求方原文 http 按实测修正）；`/mcp/sse` 当前实测返回 HTML=**gateway route-sync 尚未渲染 mcp 路由段**——渲染就绪后形态即此（SSE 流形态已容器内实测，见 2.3） |

> 聚合范围（round-12 实测更新）：**四站 sse 端点各自聚合本站工具**——8888=github 48、
> 8890=gerrit 7、8891=atlassian 96、8892=jenkins 12（supervisor 四程序编排，每站
> supergateway 独立 stdio 子进程）。round-8 前形态（仅 8888 聚合 github）已由本轮
> 修复取代；DSH/Magpie 接入 = 每站一条 mcpServers sse 条目（见 2.2）。

### 2.2 通用接入配置（可直接复制——四站 sse 条目形态）

任意支持 SSE transport 的 MCP 客户端（DSH/Magpie/Cursor 等）——**每站一条 mcpServers
条目，凭证零出容器**（部署侧已接线）：

```json
{
  "mcpServers": {
    "mcp-gw-github":     { "url": "http://<宿主IP>:8888/sse", "transport": "sse" },
    "mcp-gw-gerrit":     { "url": "http://<宿主IP>:8890/sse", "transport": "sse" },
    "mcp-gw-atlassian":  { "url": "http://<宿主IP>:8891/sse", "transport": "sse" },
    "mcp-gw-jenkins":    { "url": "http://<宿主IP>:8892/sse", "transport": "sse" }
  }
}
```

- 宿主直连：ports 取消注释（四端口）后如上；**零暴露默认形态**=同网客户端用容器名
  `http://mcp-gw:<端口>/sse`（DSH 宿主场景经 docker exec stdio 形态见 §③——立即可用）；
- gateway 反代就绪后 `<宿主IP>:<端口>` 可换 `https://<gateway>/mcp/*` 前缀形态；
- DSH 配置落点指引见 [§③](#③-接入-dsh-步骤stdio-形态)；Magpie 落点见 [§④](#④-接入-magpie-等-agent-步骤stdio-形态)；
- stdio 形态（docker exec 逐站条目）保留为 §③④——两种形态互补（URL 需端口暴露，
  stdio 零暴露立即可用）。

### 2.3 命令行验证（可直接复制，逐条含预期输出）

> 命令经 `docker exec` 包裹（宿主直接可复制执行——ports/route-sync 未生效前的可用形态；
> 同网客户端/宿主直连视角按 2.1 分支替换 URL，命令形内一致）。

**a) curl SSE 端点连通（起始事件实测形态）**

```bash
timeout 15 docker exec mcp-gw curl -sN --max-time 8 http://127.0.0.1:8888/sse
```

预期输出（实测原文）：

```
event: endpoint
data: /message?sessionId=<uuid>
```

**PASS 标准**：出现 `event: endpoint` 行且 data 含 `/message?sessionId=`。

**b+c+d) initialize → tools/list → 站点级只读调用（一次会话三步，JSON 走文件免转义）**

```bash
docker exec -i mcp-gw sh -s <<'EOF'
curl -sN --max-time 30 http://127.0.0.1:8888/sse > /tmp/sse.log 2>/dev/null &
sleep 3
EP=$(grep -o 'data: .*' /tmp/sse.log | head -1 | cut -d' ' -f2)
post() { printf '%s' "$2" > /tmp/r.json; curl -s -X POST -H 'Content-Type: application/json' --data-binary @/tmp/r.json "http://127.0.0.1:8888$EP" -o /dev/null -w "POST $1 %{http_code}\n"; }
post initialize '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"probe","version":"0"}}}'
post tools_list '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
post search '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"search_repositories","arguments":{"query":"ai-infra mcp","perPage":1}}}'
sleep 10
echo '--- b) initialize：serverInfo ---'
grep -o '"serverInfo":{"name":"[^"]*"' /tmp/sse.log | head -1
echo '--- c) tools/list：工具数 ---'
python3 -c "import json
for l in open('/tmp/sse.log'):
    if l.startswith('data:') and '\"id\":2' in l:
        print(len(json.loads(l[5:])['result']['tools']), 'tools'); break"
echo '--- d) search：真实数据（截 200 字符）---'
python3 -c "import json
for l in open('/tmp/sse.log'):
    if l.startswith('data:') and '\"id\":3' in l:
        d = json.loads(l[5:])
        t = d['result']['content'][0]['text']
        print('isError:', d['result'].get('isError', False))
        print(t[:200]); break"
EOF
```

预期输出（实测原文）：

```
POST initialize 202
POST tools_list 202
POST search 202
--- b) initialize：serverInfo ---
"serverInfo":{"name":"github-mcp-server"
--- c) tools/list：工具数 ---
48 tools
--- d) search：真实数据（截 200 字符）---
isError: False
<真实仓库检索文本（json 列表/仓库名）>
```

**PASS 标准**：三条 POST 均 **202**（supergateway 异步语义：202=已受理，响应走 SSE 流）；
serverInfo=github-mcp-server；工具数 ≥1（实测 48）；search isError=False 且文本不含
login/device 引导（=真实数据；容器 env 无有效 token 时为设备流引导——协议通、数据需
token，见 §⑥）。

> ⚠️ 健壮性注记（实测）：向 `/message` POST **畸形 JSON** 会使 supergateway 2.7.0
> 崩溃退出（body-parser 未捕获异常）→ 容器重启（`make reload` 恢复）。本节命令已用
> 文件形态规避 shell 转义损坏；自研客户端务必发送合法 JSON。

### 2.4 验证核对表

| 命令 | PASS 标准 | 失败排查 |
|---|---|---|
| a) curl SSE | `event: endpoint` + sessionId | 连接拒绝=地址/端口形态错（2.1 表）；宿主 8888 无监听=ports 未生效属预期（用 docker exec 包裹形态） |
| b) initialize | POST **202** + 流中 serverInfo.name | 404=sessionId 失效（重开 SSE 会话）；流空=等待加长 |
| c) tools/list | 202 + 工具数 ≥1（实测 48） | 空=聚合子进程未起（docker logs mcp-gw 查 github-mcp-server） |
| d) search | isError=False + 真实文本 | 设备流引导=无 token；401/403=token 失效（§⑦ 轮换） |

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

stdio 形态见 §③/§④；URL（sse）形态见 §②。

### 5.3 反代 vs ports 直连对比

| 维度 | gateway 反代（默认） | ports 直连（可选） |
|---|---|---|
| 宿主端口 | 8000（HTTPS，gateway 终止 TLS） | 8888（1:1） |
| 客户端可达 | 集群内经 gateway 统一入口（`https://<宿主>:8000/mcp/sse`） | 局域网直接 `http://<宿主>:8888/sse` |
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
docker logs --tail 50 mcp-gw                   # 部署/运行日志（直连形态零文件落盘）
docker logs --tail 50 mcp-gw                   # 部署/运行日志（直连形态零文件落盘）
docker exec mcp-gw sh -c 'curl -s http://127.0.0.1:8888/ -o /dev/null -w \"探针 %{http_code}\n\"'   # 服务探针
```
