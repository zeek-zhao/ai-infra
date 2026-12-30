# gateway 项目改造方案（PLAN.md——四项零代码方案，需求方核后实施）

> 方案轮产出（零代码改动）；实施分支 feat/gateway-impl-XX（需求方核后开）。

## 1) compose 全容器 UID/GID 自动获取生效

### 现状
双容器（gateway-net/gateway-app）默认 root 运行（compose 无 user: 键）——root 服务创建的
runtime/ 文件属主=root（需求方本地用户不可增删改查）。

### 方案
```yaml
# compose/docker-compose.yml 双服务追加
    user: "${HOST_UID}:${HOST_GID}"
```
- make env 渲染链：env-render.py 追加 HOST_UID=$(id -u)/HOST_GID=$(id -g)（宿主数值
  自动获取，auto→数值语义既有 ✓）
- **进程级 root/降权裁决**（root 必需清单）：
  - tailscaled：**root 运行**（tun 内核操作 NET_ADMIN 必需——gosu 降权后 tun 不可用）
  - caddy：**root 运行**（特权端口 443 绑定——或 setcap cap_net_bind_service 替代）
  - python 业务（stage1-network/net-discover）：**降权运行**（纯文件/HTTP 操作）
  - 发现器：**降权运行**（docker.sock :ro 只读——root 仅 socket 读取）
- **root/降权混合实现**：compose `user:` 键设降权默认；root 必需进程（tailscaled/caddy）
  在 entrypoint 内 `gosu root` 提权（devbox-dsh 既有 gosu 依赖镜像内已有）
- **chown_sweep 兜底**：root 服务产物周期 sweep chown HOST_UID:HOST_GID（net-discover
  既有实现 ✓）——全容器覆盖确认

### 覆盖确认
| 进程 | 容器 | 运行身份 | 理由 |
|---|---|---|---|
| tailscaled | gateway-net | root | tun NET_ADMIN |
| easytier-core | gateway-net | root（或 HOST_UID+NET_ADMIN）| tun |
| stage1-network.py | gateway-net | HOST_UID | 纯文件/探针 |
| net-discover | gateway-net/app | HOST_UID | docker.sock :ro 读取 |
| caddy | gateway-app | root（443 绑定）或 setcap | 特权端口 |
| 静态 homepage | — | — | 静态文件无身份 |

## 2) ORG=需求方值形态

### 现状
compose `image: ${IMAGE:-ghcr.io/ORG/ai-infra/gateway:stable}`——ORG 字面占位（.env
渲染 IMAGE 键=make env gw-yaml-to-vars 产物含需求方实际值（GW_VARS IMAGE_REF 既有 ✓））。

### 方案
- ORG 不做独立变量：IMAGE 键已含需求方实际值（gw-yaml-to-vars 渲染链从 config
  或内建缺省推得——需求方 .env 内 IMAGE=ghcr.io/USERNAME/ai-infra/gateway:stable）
- **确认落位**：make env 后 `grep IMAGE compose/.env` → 需求方实际值（掩码视图
  zeek-zhao——.env gitignore 零入库）

## 3) TS_HOSTNAME 机制梳理+单独测试

### 现机制全链走读
```
┌─ state 持久化（IP 漂移根治——impl-19 ✓）───────────────────┐
│ tailscaled.state 在位                                      │
│  → 同节点 up 复用（同 IP/免删建）                           │
│  → 非本身份残留清理（startswith("gateway") && !Self.ID）    │
│    expire+DELETE 逐台（rc 判断既有 ✓）                     │
├─ state 缺失=首启───────────────────────────────────────────┤
│  → 按名删建（find_named 前缀匹配→expire+DELETE）           │
│  → tailscale up --authkey --hostname                      │
└──────────────────────────────────────────────────────────┘
→ MagicDNS 域名探测（Self.dnsName 优先/HostName+Suffix 构造回退 ✓）
→ 官方证书 cert_gate（在位复用/300s 拉取 ✓）
```

### 需求方要求（踢下线再上）差距分析
- 需求方口径「存在同名→删→再上线」：**按名删建分支**（state 缺失路径）语义匹配 ✓
- **state 命中路径不走删建**（IP 稳定优先——需求方方案 ✓ impl-19 拍板）
- **残留清理覆盖**：变体节点（gateway-2/3/4）=前缀匹配扩展（impl-25 ①✓）
- **gap=残留清理在 state 命中路径的执行时机**（up 成功后才跑——join 前残留未清
  可能致 hostname 重名分配 -2/-3 变体）→ **方案**：up 前先跑残留清理段（前置化）

### 单独测试形态（TS 流程单测入口）
**选型：`make ts-reset` 独立目标**
```makefile
ts-reset:
	@echo "[ts-reset] 清理 TS 节点+强制重新 join（IP 会变——确认后继续）"
	docker exec gateway-net tailscale --socket=... logout
	docker exec gateway-net python3 /opt/ai-infra/scripts/tailscale-setup.py
```
- 一命令触发 TS 单门全流程（logout→按名删建→up→ip4/域名→cert）
- 与 make up 独立（不影响其他三门）——**选型理由**：TS 流程=独立 setip/ACME 慢操作，
  单独入口=排查/复测零干扰其他门

### 机制文档化
本节即（走读+对照+gap+选型）——实施时同步至 README.md「TS_HOSTNAME 机制」附录节。

## 4) ET config 参数动态传入+依赖清单

### 挂载/传参链核验（现状 ✓）
```
gateway.yaml components.easytier.config_file（宿主路径）
  → net-discover.py ET toml 中转（cp → shared-conf/easytier/config.toml）
  → compose 目录挂载 runtime/shared-conf/easytier:/etc/easytier:ro
  → easytier-core -c /etc/easytier/config.toml
  → easytier-setup.py 探针（dhcp/ipv4 解析→tun0 ioctl 校验）
```
- net-discover 中转（impl-25 ②a ✓）——**compose 薄层版** stage2 脚本中转段退役
  （单点化 ✓ net-discover 起始渲染含 ET 中转 ✓）
- **gap=Makefile env 前置链 cp 中转**（make up→env→cp toml→shared-conf）——与
  net-discover 中转双点冗余（net-discover 起始渲染已覆盖）→ **保留双点无害**
  （env 前置=Stage1 前落位/net-discover=app 容器内再次确认）

### ET 依赖清单（逐项）
| 依赖 | 形态 | 现状 |
|---|---|---|
| tun 内核能力 | NET_ADMIN cap+/dev/net/tun device | ✓ compose 既有 |
| config_file | gateway.yaml → shared-conf 中转 → 挂载 | ✓（双点冗余） |
| peers | toml [[peer]] 段（txt://net.qicwken.top 等）| ✓ toml 既有（外部依赖——对端在线） |
| listeners | toml listeners 段（wg/tcp/udp 11011 等）| ✓ toml 既有 |
| network_identity | toml network_identity 段 | ✓ toml 既有 |
| state 持久化 | 未实现（ET 无 state 文件——每次重启 peers 重连/虚 IP 由 toml 静态=稳定 ✓）| 静态 IP 形态无 state 需求 ✓ |
| 虚拟 IP | toml ipv4=10.126.126.10/24 静态 | ✓（gate_ip 派生键退役——toml 单源） |

### 结论
ET 除 toml 配置文件外，运行依赖=**内核 tun 能力（NET_ADMIN+/dev/net/tun）**+**
对端网络在线（peers 连通）**——编排侧零新增依赖。

## 验证矩阵
| 验证项 | 形态 |
|---|---|
| UID/GID | 容器内 id==宿主 id；runtime/ 文件需求方 uid 可 CRUD |
| ORG/IMAGE | .env IMAGE=需求方实际值（掩码视图核） |
| TS ts-reset | IP 变化（按名删建）→state 落盘→重启复用→IP 稳定 |
| ET 依赖清单 | 逐项核验（tun/config/peers/listeners/identity） |
| make up 全自动 | 状态表实时/终态清单/恒 exit 0 |
