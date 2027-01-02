# gateway-net 双模式并发测试方案（dual-mode——host+shared 两实例并发）

> 状态：**形态已拍板并实施（2027-01-01 需求方裁决；2027-01-02 双源直配修订）——ET=双源直配双 toml：shared=easytier-a@10.126.126.11、host=easytier-b@10.126.126.12（需求方 toml 目录引导件，自行维护）+双实例重布（原单实例栈按 project 清理）+双栈保持运行供验收。本方案文档留存隔离矩阵/流程/冲突清单作实施依据。**（v9：第三网络门移除——矩阵/清单对应行删除。）
> 口径：需求方拍板"理论上 IP/名称等都需要区别"——本方案逐资源给出 distinct 判定，唯一硬冲突点=ET 同 mesh 同 IP（§3/§4.1，已按形态②解决）。

## 1 资源隔离矩阵（双实例并发——逐资源判定）

| 资源 | shared 实例（A） | host 实例（B） | 判定 |
|---|---|---|---|
| compose project | gateway-net | gateway-net-host（-p 指定） | distinct ✓ |
| 容器名 | gateway-net | gateway-net-host（override 指定） | distinct ✓ |
| 网络形态 | 桥接（容器自身 netns） | network_mode: host（宿主 netns） | netns 隔离 ✓ |
| compose 网络 | gateway-net_default | host 形态无桥接网 | ✓ |
| 数据卷 | gateway-net-data（字面名） | gateway-net-host-data（override 指定） | distinct ✓ |
| TS 节点名 | gateway（MagicDNS=gateway.tail0b7621.ts.net） | gateway-host（=gateway-host.tail0b7621.ts.net） | distinct ✓——同一 tailnet 多节点合法 |
| TS join IP | 100.x 新分配 | 100.x 新分配（必然互异） | 自动 distinct ✓ |
| TS state | 卷内 state/tailscale 子路径 | 同（各自卷） | ✓ |
| TS authkey | 同一 reusable key（多设备合用合法——authkey 非冲突资源） | 同 | ✓ |
| ET toml | 派生 et-a.toml（dev_name=easytier-a / ipv4=10.126.126.11） | 派生 et-b.toml（dev_name=easytier-b / ipv4=10.126.126.12）——调试期默认，yaml 可覆盖 | distinct ✓（形态②自动派生） |
| tun 设备 | 容器自身 netns 内（easytier-a） | 宿主 netns（easytier-b） | netns 隔离+dev_name distinct ✓ |
| 服务端口 | 报告页 :80（netns 内独占） | 报告页 127.0.0.1:18080（loopback） | ✓ 零宿主端口映射 |
| supervisord socket/日志 | 各自容器文件系统 | 同 | ✓ 跨容器天然隔离 |
| /dev/net/tun+NET_ADMIN | 挂载声明 | 挂载声明 | 设备文件共享、tun 创建 per-netns ✓ |

## 2 并发部署+测试流程（已实施口径）

1. 实例 A：-p gateway-net -f docker-compose.yml up（shared 默认）。
2. 实例 B：-p gateway-net-host --env-file compose/.env.host -f docker-compose.yml -f compose.host.yml -f compose.host-override.yml up（host 形态+distinct）。
3. 逐实例总检：make check / make check-host（NET_CT_NAME 参数化）。
4. TS 双节点断言：api devices 前缀 gateway → **恰 2 台**（gateway+gateway-host）双 online、join IP 互异、MagicDNS 各自精确名。
5. 跨实例干扰测试：B 实例 restart all → A 实例零扰动断言（tailscale.json IP 不变+状态 online+easytier-core PID 不变）；反向同口径。
6. 资源隔离断言：docker ps 两容器并存；volume ls 两卷；TS 节点名 distinct；ET IP distinct。
7. 清理：B 实例 `down -v`（按 project 过滤）；A 实例按验收窗口保持。

## 3 冲突点全清单

| 冲突点 | 结论 |
|---|---|
| 端口 | A 报告页 :80（netns 内）；B 报告页 127.0.0.1:18080（loopback）——零宿主端口映射 ✓ |
| tun 设备名 | easytier-a（A netns）/ easytier-b（B host netns）——netns 隔离+distinct ✓ |
| TS hostname | 配置区分（gateway / gateway-host）——✓ |
| TS 节点/IP | 同 tailnet 多节点合法；join IP 自动分配互异——✓ |
| ET IP | 形态②派生 distinct（.11/.12）——✓ |
| 卷名 | distinct——✓ |
| 容器名 | distinct——✓ |
| compose 网络 | distinct project→distinct 网络名——✓ |

## 4 需求方拍板记录（已裁决）

4.1 ET 形态：**②变体=自动派生双 toml**（shared=.11/easytier-a、host=.12/easytier-b 调试期默认；gateway-net.yaml 可覆盖）——已实施。
4.2 实例 A 口径：双实例重布（原单实例栈按 project 清理重布）——已实施。
4.3 形态②宿主 netns tun 授权：需求方拍板②即含授权——已实施。
4.4 B 实例生命周期：双栈保持运行供需求方远程验收。
