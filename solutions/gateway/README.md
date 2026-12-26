# gateway

> 这份文档管什么：gateway 方案的目录结构、一键启动、端口/访问入口与故障排查。
> version: 1.0.0

## 1 目录结构（gateway 四件套）

部署后 `gateway/` 目录（按方案隔离）：

```
solutions/gateway/
├── Makefile            ← 一键启动入口（make up/down/logs/certs/check/reload）
├── gateway.sample.yaml ← 配置样例（最全配置项）
├── gateway.yaml        ← 正式配置（gitignore；cp sample → 填写）
└── deploy/             ← 部署声明模板

<部署根>/gateway/
├── config.yaml         ← 配置唯一源（问卷答案落盘；手编后 make up 生效）
├── certs/              ← certgen 产物（gateway.crt/key；容器 ro 挂载）
├── render/             ← 渲染产物（Caddyfile；每次部署前清旧重渲）
└── state/              ← 运行状态（声明渲染/answers）
```

## 2 快速开始

```bash
cd solutions/gateway
cp gateway.sample.yaml gateway.yaml   # 若仓库无 gateway.yaml
vim gateway.yaml                       # 填写（image/https_port/组网开关…）
make up                                # 非交互部署（certs/config 就绪+拉起+VER）
```

浏览器验收：`https://<宿主>:<https_port>/`（homepage 200；自检卡片点击出报告）。

## 3 常用 make 目标表

| 目标 | 作用 | 说明 |
|---|---|---|
| make up | 非交互部署 | deploy_suite_run（读 config.yaml 唯一源；certs/config 就绪） |
| make down | 停容器 | docker rm -f gateway（certs/render/config 保留） |
| make logs | 容器日志 | docker logs -f gateway |
| make certs | certgen/核验 | 自签 825 天（已在位跳过） |
| make check | preflight 预检 | 端口占用/镜像在位 |
| make reload | 重渲染+热加载 | route-sync 触发重渲染 + caddy reload |
| make config | 生成 config.yaml | 缺省=探测+登记值（PUID=id -u） |

## 4 端口与访问入口表

| 入口 | 地址 |
|---|---|
| homepage UI | https://<宿主>:8000/ |
| 统一质检报告 | https://<宿主>:8000/selfcheck/ |
| 服务路由 | /mcp/ /ttyd/ /files/（标签动态发现自动渲染） |
| SSH（devbox-ssh） | ssh -p 8888 dev@<宿主> |
| VPN 端口 | <宿主>:9999（组件启用时生效） |

## 5 故障排查

| 现象 | 排查 |
|---|---|
| make up 后 VER-001 回滚 | docker logs gateway；渲染产物缺失时先 make certs 再 make reload；配置错误核对 config.yaml |
| /svc/ 路由未出现 | 服务容器需带 ai-infra.service.* 标签且与 gateway 同网（ai-infra-net）；route-sync 巡检 60s（ROUTE_SYNC_INTERVAL 可配） |
| /selfcheck/ 报告空 | docker logs gateway 查 selfcheck；sock ro 挂载需在位 |
| 证书告警 | certgen 自签预期（LAN 首访手动信任） |
| 组件不生效 | config.yaml gateway_tailscale/easytier/cloudflared 需 true 且重部署 |
