# gateway-net 报告合成+CF 方案（report/CF——零代码方案轮+CF 测试即做）

> 状态：**方案先行——待需求方确认（§1–§4 版式/schema/形态/程序）后实施**；CF 测试已即做（§5 实测结论：现凭据无效需重签）；固定域名方案（§6）凭据有效后实施。
> 红线：CF 凭据零回显零入库；双栈零触碰（CF 测试=API 调用零栈操作）。

## 1 单 YAML 元数据（network-report.yaml——schema 逐字段，需求方审）

```yaml
instance: gateway            # 实例标注：shared=gateway / host=gateway-host
generated_at: "2027-01-02T14:00:00+08:00"  # 合成时点（ISO8601）
gates:                       # 逐门数组（network-prep 三门产出扩展）
  - gate: Tailscale          # 门名（Tailscale/EasyTier/cloudflared）
    status: 成功             # 成功|未就绪|跳过
    url: gateway.tail0b7621.ts.net
    reason: ""               # 未就绪原因（逐门）
    hint: ""                 # 下一步提示（逐门）
    probed_at: "…"           # 单门探测时点（新增字段——消除快照时滞歧义）
ts:                          # TS 节点卡（tailscale.json 权威值）
  hostname: gateway
  ip4: 100.88.240.38
  dns_name: gateway.tail0b7621.ts.net
  tls: true                  # 官方证书态
et:                          # ET tun 卡（easytier.json+实测）
  dev_name: easytier-a
  ip4: 10.126.126.11
  mesh_ok: false             # mesh 互联态（对端 ping 实测）
registry: []                 # 名录（discover 归 app 域——net 侧预留空数组）
```

## 2 HTML 报告（net-page-render.py——实施轮新脚本，渲染链 report.yaml→HTML）

单静态页（inline CSS 零外链零 JS 依赖）：页头（实例名+generated_at+轮询周期标注）→ 三门状态表（gate/status/url/reason/hint/probed_at 六列）→ TS 节点卡（hostname/ip4/dns_name/证书态）→ ET 卡（dev_name/ip4/mesh_ok）→ 名录表（预留）→ 页脚（下次刷新倒计时）。
落盘：卷内 /data/report/network-report.yaml + /data/report/index.html——**原子替换**（tmp 写→os.replace，零半成品可见）。

## 3 容器 :80 放出（形态+冲突核验实测）

- **实测**：宿主 :80 已被监听（0.0.0.0:80）——归属=caddy（app 域宿主直跑，supervisord-caddy.conf 双实例进程实证）；11010/33355 宿主面无监听。→ B（host netns）:80 与 caddy 冲突。
- **裁决形态（需求方拍板落地）**：python http.server；**A=绑 0.0.0.0:80（netns 独占零冲突零暴露）✓；B=绑 127.0.0.1:18080（loopback-only）**——bind 实测：127.0.0.1:8080=EADDRINUSE（devbox-dsh `0.0.0.0:8080-8081` 映射通配占 loopback）、:80=Permission denied（caddy）、**18080=可绑 ✓**。
- **B 反代链**：app-B caddy（宿主 netns 同 netns）反代 → 127.0.0.1:18080（/net 路由）——**零宿主端口映射零外部暴露** ✓（:8088 方案作废）。
- **需求方访问两路径（可行性）**：①主路径=app 域 caddy 门 /net——A=反代至 A 容器 bridge IP:80（docker inspect 动态获取，宿主→桥接网天然可达）、B=反代至 127.0.0.1:18080 ✓；②直连容器=宿主 SSH 跳板（docker exec / 容器 IP curl——技术可行非浏览器直连，备援）。
- **全程零 -p 映射零新增宿主端口** ✓（:80/:18080 均 netns 内/loopback）。
- 纪律口径：net 平面"零监听"按需求方明确要求放宽为**仅报告页一个只读静态监听**（放行依据=需求方口径；无写接口）。

## 4 60s 定时刷新（report-refresh program——Q1 改进提案①落地形态）

supervisord-<实例>.conf 增 program：
```
[program:report-refresh]
command=python3 /opt/ai-infra/scripts/prep/report-refresh.py
autostart=true
autorestart=true
startsecs=0
```
循环体（report-refresh.py）：合成 network-report.yaml（调 network-prep 核备逻辑）→渲染 index.html→原子替换→sleep 60。状态表时滞从"up/reload 触发制"收敛为 ≤60s+探测时点逐门标注（Q1 四段说明的落地闭环）。

## 5 CF 测试结果（即做——三阶段拒因链实测）

| 阶段 | 凭据形态 | 端点 | 实测结果 |
|---|---|---|---|
| 1（初测） | Global 双头+**空 email** | /user | 400/6003——根因=email 缺失 ✓（需求方判断证实） |
| 2（32hex 期） | Bearer verify / Global+空 email | verify、/user | 400/6003——32hex 既非有效 API Token 也非 Global Key |
| 3（email 在场复测） | Global 双头（真实 email）+53hex key | /user、/zones | **400/6003——53hex 非 Global API Key（Global=37hex 特征）** |
| 3（同 key Bearer） | Bearer verify | /user/tokens/verify | **401/1000 Invalid API Token——亦非有效 API Token** |

**可用性判定：当前 CF_KEY（53hex）两形态皆无效——该值本身不是 Cloudflare 凭据（疑他系统 token 或过期值），需求方侧重签。**
重签指引（与三问报告 Q3 一致）：推荐 API Token（Create Custom Token；最小授权=Account→Cloudflare Tunnel→Edit+Zone→DNS→Edit+Zone→Zone→Read，指定 zone）；备选 Global API Key（37hex，dash→My Profile→API Tokens 页底部）+配对 email（现 email 在场可配对）。补齐后填 gateway-net.yaml→make env/env-host→reload 双实例→CF 门转绿。

## 6 CF 固定域名方案（凭据有效后实施——说明）

1. tunnel 按名创建 per 实例：A=`aiinfra-gw-a` / B=`aiinfra-gw-b`（distinct——幂等按名，已存在即复用）。
2. route DNS：CNAME `gw-a.<zone>`→`<tunnel-a-id>.cfargotunnel.com`；`gw-b.<zone>`→`<tunnel-b-id>.cfargotunnel.com`（<zone>=凭据有效后 /zones 取证；当前拒因不可取）。
3. tunnel ingress：gw-a→A 实例报告页（http://localhost:80）；gw-b→B 实例报告页（http://localhost:8088，per §3 拍板）。
4. **访问链路**：用户→CF 边缘→tunnel（实例出站连接——零入站端口）→实例报告页。**双实例公网均可达：host 与 shared 形态无差别（tunnel 均出站，绕过 netns/端口差异）**。
5. 实施依赖：CF 凭据有效（§5 重签）+需求方确认域名前缀（gw-a/gw-b 可改）+B 端口拍板（§3→已定 18080）。

## 7 CF 专用 Token 自动化流程（管理员 Token 派生专用 Token——需求方照做指引）

### 7.1 管理员 Token 获取（需求方一次性）

dash.cloudflare.com → My Profile → API Tokens → Create Token → Create Custom Token：
- 权限勾选：**Account → API Tokens → Edit**（创建/派生子 token 所必需）＋ **Zone → Zone → Read**（zone 清单与派生 DNS 策略用）
- Resources：Include → All zones（或指定 zone）
- 复制生成的一次性管理员 Token（仅派生期使用——**派生完成即可撤销**）

### 7.2 脚本流程（实施轮：scripts/config/cf-token-provision.py）

1. 读管理员 Token（env CF_ADMIN_TOKEN / 交互提示——零回显零入库，仅内存）
2. GET /user/tokens/permission_groups → 取权限组 id（Cloudflare Tunnel Edit / DNS Write / Zone Read）
3. POST /user/tokens → 创建专用 token `aiinfra-gateway-net`：policies=Account:Cloudflare Tunnel Edit（account 资源）+ Zone:DNS Edit + Zone:Zone Read（**指定 zone 资源**——zone 名经 /zones 取证）
4. 专用 Token 落 .secrets/cf（CF_KEY 字段替换无效值；0600；零回显零入库）
5. GET /user/tokens/verify（Bearer 专用 token）→ 校验 ✓
6. cloudflared tunnel create `aiinfra-gw-a` / `aiinfra-gw-b`（distinct——幂等按名）+ route dns CNAME `gw-a.<zone>` / `gw-b.<zone>` → 各 tunnel id
7. tunnel 运行于 A/B 实例（出站连接）→ **可访问性验证 curl https://gw-a.<zone> / https://gw-b.<zone>**（host+shared 双实例兼顾 ✓——tunnel 均出站形态）

### 7.3 使用说明（交付件）

流程七步（7.2）/权限清单逐条（7.1 管理员权限 vs 7.2 专用 token 最小集=Cloudflare Tunnel Edit+DNS Edit+Zone Read）/域名表（gw-a→A 实例、gw-b→B 实例）/管理员 Token 撤销指引（派生完成即撤——My Profile→API Tokens→Delete）。
