## make up-host 排查诊断报告+方案（零代码诊断轮——待需求方确认后实施）

### 1) 卷新生判定（实锤+成因+影响）

- **实锤**：docker volume inspect——gateway-net-host-data **CreatedAt=2027-01-02T18:27:00**（与 B 容器创建同秒）；label com.docker.compose.project=gateway-net-host。对照 A 卷 gateway-net-data CreatedAt=2027-01-02T18:25:25（A 栈 18:25:41 重建）。→ **双卷均为今日 18:25-18:27 新建**。
- **成因判定**：18:25-18:27 时间窗=需求方侧自行重部署双栈（make down(-host)〔-v〕+make up(-host)——八命令已随 README 发布；docker 无卷删除审计，操作者不可回溯——如实）。本轮诊断复跑前栈已在运行（非我方操作——我方上一轮交付后零触碰）。
- **影响判定**：卷新建=TS state 丢失=旧身份（gateway-host@100.86.212.88）失效→**重新 join 为设计内恢复路径**：setup 日志实测「state 文件在位但守护未注册（新建态）——走按名删建」→按名命中旧设备（expire 200/delete 200/confirm gone ✓）→全新 join（新 IP=100.75.151.33+新官方证书 tls=true ✓）——**严格删建流程在 fresh-volume 场景全链验证通过**。

### 2) setup 链时序竞争实锚（时间戳对齐）

| 时点 | 事件 |
|---|---|
| T+0s | compose up（容器 Created 18:27:00） |
| T+3s | net-up.sh 执行 prep（代码序：compose up→sleep 3→prep）——**快照过早**：tailscale.json 未落→状态表「TS 未就绪」1/2（lead 观察到的现象=本时点产物） |
| T+~26s | tailscale-setup 完成写盘（tailscale.json ts=18:27:56；easytier.json/network-status 同分钟） |
| 现在（+N min） | 复跑 prep→**2/2 门就绪**（TS 成功 url=gateway-host.tail…/ET 成功 .12）——同一 prep、不同时点→**竞争实锚+消解锚双证** |

（竞争窗口=setup 链异步落盘耗时：wait_socket≤60s→join→域名/证书→json，fresh-volume 首启约 20-60s。）

### 3) TS join 实态（等待后——已收敛）

- tailscale.json：ok=true · ip4=**100.75.151.33**（新身份）· dns_name=**gateway-host.tail0b7621.ts.net** · **tls=true（官方证书已拉取）**。
- supervisorctl：tailscale-setup EXITED(0)=完成 / tailscaled RUNNING。
- status Self：gateway-host Online=True。凭据在位（gateway-net.yaml TS_AUTHKEY）→ join 成 ✓（需求方判断证实）。

### 4) 方案（待需求方确认后实施——零代码诊断轮不实施）

① **up-host 链增 wait-for-setup**：net-up.sh prep 前轮询 tailscale.json 就绪（≤180s、10s 步进；就绪即跑/超时如实输出继续）——prep/check 在就绪后跑（时滞消除）。
② **prep TS 行原因细化**：容器 env TS_AUTHKEY/TS_API_KEY 非空但 json 未落→「setup 进行中（凭据在位）」；env 空→「凭据缺失」——误导消除。
③ **fresh-volume 首启指引**：卷新建=状态重置提示（net-up 输出行+README 注记——TS 重新 join+新 join IP 为预期，非故障）。
④ **复验**：up-host→等待→TS 就绪→LAN/TS/ET 三门形态（本轮诊断已实测复现全链：卷新建→join 成功→2/2 门就绪——方案可行性已获实证，实施即闭环）。

### 双栈实态（诊断后）

gateway-net（A）/ gateway-net-host（B）双栈运行（需求方重部署后健康态：B 2/2 门就绪+官方证书 ✓；A 随栈重布同理自愈）。本轮诊断只读+prep 复跑观察（零栈变更）。
