# gateway-net 双模式并发测试方案（dual-mode——host+shared 两实例并发）

> 状态：**形态已拍板并实施（2027-01-01 需求方裁决）——ET=形态②变体"自动派生双 toml"：shared=.11/easytier-a、host=.12/easytier-b（调试期默认，gateway-net.yaml 可覆盖）+双实例重布（原单实例栈按 project 清理）+双栈保持运行供验收。本方案文档留存隔离矩阵/流程/冲突清单作实施依据。**
> 口径：需求方拍板"理论上 IP/名称等都需要区别"——本方案逐资源给出 distinct 判定，唯一硬冲突点=ET 同 mesh 同 IP（§3/§4.1）。

## 1 资源隔离矩阵（双实例并发——逐资源判定）

| 资源 | shared 实例（A） | host 实例（B） | 判定 |
|---|---|---|---|
| compose project | gateway-net | gateway-net-host（-p 指定） | distinct ✓ |
| 容器名 | gateway-net | gateway-net-host（override 指定） | distinct ✓ |
| 网络形态 | 桥接（容器自身 netns） | network_mode: host（宿主 netns） | netns 隔离 ✓ |
| compose 网络 | gateway-net_default | host 形态无桥接网 | ✓ |
| 数据卷 | gateway-net-data（字面名） | gateway-net-host-data（override 指定） | distinct ✓ |
| TS 节点名 | gateway（MagicDNS=gateway.tail0b7621.ts.net） | gateway-host（=gateway-host.tail0b7621.ts.net） | distinct ✓——同一 tailnet 多节点合法 |
| TS join IP | 100.110.21.47（现运行栈复用则不变） | 100.x 新分配（必然互异） | 自动 distinct ✓ |
| TS state | 卷内 state/tailscale 子路径 | 同（各自卷） | ✓ |
| TS authkey | 同一 reusable key（多设备合用合法——authkey 非冲突资源） | 同 | ✓ |
| ET toml | 需求方 toml（dev_name=easytier / ipv4=10.126.126.3） | **拍板项 §4.1**：形态①=无（ET 跳过）；形态②=第二 toml（distinct ipv4+建议 distinct dev_name——需求方编制） | **唯一硬冲突点** |
| tun 设备 | 容器自身 netns 内 | 宿主 netns（形态②时） | netns 隔离天然无冲突；形态②涉宿主网络面=授权项 §4.3 |
| CF | 条件跳过（守卫路径——凭据未决） | 条件跳过（同） | ✓ 零变更零冲突 |
| 服务端口 | 无监听（net 平面纯出站） | 无监听 | ✓ |
| supervisord socket/日志 | 各自容器文件系统 | 同 | ✓ 跨容器天然隔离 |
| /dev/net/tun+NET_ADMIN | 挂载声明 | 挂载声明 | 设备文件共享、tun 创建 per-netns ✓ |
| docker.sock | 不挂载（发现归 app 域） | 同 | ✓ |

## 2 并发部署+测试流程（实施轮执行口径）

- **口径推荐（§4.2）**：实例 A=现运行 shared 栈复用（需求方验收窗口零触碰）；实例 B=host 形态新起并发——双模式并发即达成，A 全程零重启。
1. 实例 B 起动：`docker compose -p gateway-net-host --env-file <B.env> -f compose/docker-compose.yml -f compose/compose.host.yml -f compose/compose.host-override.yml up -d`（override=容器名/卷名 distinct；B.env=TS_HOSTNAME=gateway-host + ET per 拍板①不配 config_file）
2. 逐实例总检：`NET_CT_NAME=gateway-net make check` / B 实例以 NET_CT_NAME=gateway-net-host 执行（总检已支持容器名覆写）
3. TS 双节点断言：api devices 前缀 gateway → **恰 2 台**（gateway+gateway-host）双 online、join IP 互异、MagicDNS 各自精确名
4. 跨实例干扰测试：B 实例 restart all → A 实例零扰动断言（tailscale.json IP 不变+状态 online+easytier-core PID 不变）；反向 A restart → B 同口径断言
5. 资源隔离断言：docker ps 两容器并存；volume ls 两卷；TS 节点名 distinct（api grep 两名各一）；ET IP distinct（per 拍板形态）
6. 清理：B 实例 `down -v`（按 project 过滤，零自删守卫口径）；A 实例保持运行

## 3 冲突点全清单

| 冲突点 | 结论 |
|---|---|
| 端口 | net 平面无服务端口（纯出站）——✓ 无冲突 |
| tun 设备名 | per netns——形态①单 tun 零冲突；形态②跨 netns 同名亦无冲突（仍建议 distinct 便于运维辨识） |
| TS hostname | 配置区分（gateway / gateway-host）——✓ |
| TS 节点/IP | 同 tailnet 多节点合法；join IP 自动分配互异——✓ |
| ET IP | **拍板项**：同 mesh 同静态 IP=mesh 冲突（形态②必须 distinct ipv4；形态①不存在此面） |
| 卷名 | distinct——✓ |
| 容器名 | distinct——✓ |
| compose 网络 | distinct project→distinct 网络名——✓ |
| CF | 双实例均守卫跳过（凭据未决）——✓ 零变更 |

## 4 需求方拍板项

4.1 **ET 形态选型**：**推荐①**——host 实例跳过 ET（TS 单跑；ET 归 shared 实例）：零新增资产、零需求方 toml 编制、零宿主网络面变更。②第二 toml（distinct ipv4+建议 distinct dev_name——host 实例宿主 netns tun=宿主网络面变更，需 §4.3 授权）。③顺序切换（不满足"同时运行"测试目的——不推荐）。
4.2 **实例 A 口径**：**推荐复用现运行 shared 栈**（验收窗口零触碰，B 并发即达成双模式）；备选=双新实例（须先停现运行栈——需需求方批准）。
4.3 **形态②宿主 netns tun 授权**：宿主内核创建 tun 设备=宿主网络面变更，须需求方明确授权。
4.4 **B 实例生命周期**：测试完成即 `down -v`（按 project 过滤）？或保留观测期——请需求方指定。

## 5 实施轮微调清单（本零代码轮不实施）

1. compose.host-override.yml：容器名 gateway-net-host + 卷名 gateway-net-host-data（B 实例专用叠加层）。
2. host 实例专属 env 渲染形态：TS_HOSTNAME=gateway-host；**ET-skip 语义**——形态①下 EASYTIER_CONFIG_FILE 空（现 compose `:?` 硬拦截需兼容口径：host 形态文件集去 toml bind，或守卫按形态放行）。
3. net-up/check 实例参数化：project/容器名参数注入（总检已支持 NET_CT_NAME；net-up 需补 project/容器参数）。
4. TS 双节点断言+跨实例干扰测试脚本化留痕（命令/输出原文贴 PR）。
