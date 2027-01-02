# gateway-net 报告合成方案（report——元数据/HTML/:80/60s 定时刷新）

> 状态：**已实施（双实例运行中）**。红线：凭据零回显零入库；报告页=容器内部自服务形态（A 0.0.0.0:80 桥接 netns / B 127.0.0.1:18080 loopback——零宿主端口映射零外部暴露）。
> （历史 CF 相关章节已随 CF 面移除整体删除——见 PR #185 CF 清除轮。）

## 1 单 YAML 元数据（network-report.yaml——schema 逐字段，需求方已审）

```yaml
instance: gateway            # 实例标注：shared=gateway / host=gateway-host
generated_at: "2027-01-02T14:50:09+0800"  # 合成时点（ISO8601）
gates:                       # 逐门数组（门=LAN/TS/ET）
  - gate: Tailscale          # 门名（LAN/Tailscale/EasyTier）
    status: 成功             # 成功|未就绪
    url: gateway.tail0b7621.ts.net
    reason: ""               # 未就绪原因（逐门）
    hint: ""                 # 下一步提示（逐门）
    probed_at: "…"           # 单门探测时点（60s 循环——逐轮前移）
ts:                          # TS 节点卡（tailscale.json 权威值）
  hostname: gateway
  ip4: 100.88.240.38
  dns_name: gateway.tail0b7621.ts.net
  tls: true                  # 官方证书态
et:                          # ET tun 卡（easytier.json+实测）
  dev_name: easytier-a
  ip4: 10.126.126.11
  mesh_ok: true              # mesh 互联态（对端 ping 实测）
registry: []                 # 名录（discover 归 app 域——net 侧预留空数组）
access:                      # 对外服务访问条目（per 实例）
  shared: {host: 172.19.0.2, port: 80}     # 容器 bridge IP（动态获取）
  host: {bind: 127.0.0.1, port: 18080}     # loopback（gateway-net.yaml report.host_bind 可配置）
  self: shared               # 本报告实例
```

## 2 HTML 报告（report-refresh.py 内置渲染——零第三方依赖）

单静态页（inline CSS 零外链零 JS）：页头（实例名+generated_at+60s 周期标注）→ 三门状态表（gate/status/url/reason/hint/probed_at 六列）→ TS 节点卡（hostname/ip4/dns_name/证书态）→ ET 卡（dev_name/ip4/mesh_ok）→ 访问入口卡 → 页脚。
落盘：卷内 /data/report/network-report.yaml + /data/report/index.html——**原子替换**（tmp 写→os.replace，零半成品可见）。

## 3 :80 放出形态（需求方裁决落地）

- **A（shared 桥接 netns）**：绑 0.0.0.0:80——netns 独占零冲突零暴露 ✓（报告页经容器 bridge IP/TS/ET 门 IP 访问）。
- **B（host netns）**：绑 **127.0.0.1:18080（loopback-only）**——bind 实测：127.0.0.1:8080=EADDRINUSE（devbox-dsh 0.0.0.0:8080-8081 映射通配占 loopback）、:80=caddy 占用（Permission denied）、**18080=可绑 ✓**；caddy /net 反代对接已取消——**loopback 自服务形态定案**（gateway-net.yaml report.host_bind 可配置，EADDRINUSE 改值即可）。
- 纪律口径：net 平面"零监听"按需求方明确要求放宽为**仅报告页一个只读静态监听**（无写接口）。

## 4 60s 定时刷新（report-refresh 程序——Q1 改进提案①落地形态）

supervisord-tailscale.conf 增 program（report-refresh）：
```
command=python3 /opt/ai-infra/scripts/prep/report-refresh.py
autostart=true
autorestart=true
startsecs=0
```
循环体：三门实时探测（LAN=报告页自服务 / TS=setup 产物+在线态 / ET=toml 匹配+tun 绑定 ioctl）→元数据 yaml+HTML 渲染→原子替换→sleep 60。状态表时滞从"up/reload 触发制"收敛为 **≤60s+probed_at 逐门标注**（Q1 四段说明的落地闭环）。
