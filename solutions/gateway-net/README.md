# gateway-net —— 三网络服务纯网络方案（tailscale / easytier / cloudflared）

> 范围边界：gateway-net=纯网络准备与维持；caddy 与 discover 归 gateway-app 域（零涉及）。
> 权威文档：docs/design.md（架构/规范/文件列表/输入输出/凭据来源）/ docs/plan.md（阶段/判据/验证）/ docs/migration.md（迁移/验收/回滚）。

## 快速开始（八命令流）

```bash
make config   # 复制 gateway-net.sample.yaml → gateway-net.yaml（单源模板）
#   ↑ 按逐项注释填写凭据（来源见 design.md §7；实件 gitignore 零入库）
make env      # env-render 渲染 compose/.env（渲染产物零手工编辑）
make up       # compose up → 容器内三门核备 → 状态表渲染（N/3）
make check    # ts/et/cf 三探针+总检汇总
make reload   # 凭据/配置改后全链重建热生效
make logs     # 三服务日志跟随
make down     # 停容器清状态（卷内产物保留）
make certs    # 证书制备（SAN 按 toml 匹配值 → 卷内 certs 子路径）
```

## 单服务操作（per 服务 Makefile——supervisorctl -c 独立 conf）

```bash
cd services/tailscale && make restart   # start/reload/stop/restart/check
cd services/easytier && make check      # et-check
cd services/cloudflared && make check   # cf-check
```

## 模式切换（shared 默认 / host override）

```bash
docker compose -f compose/docker-compose.yml -f compose/compose.host.yml up -d
```

## 纪律速记

- 产物零本地目录：全部入卷 gateway-net-data（runtime/ 已裁撤——design §4.3）。
- 配置单源模板：sample → gateway-net.yaml → .env 渲染（零 .env.example）。
- 挂载唯一 bind：EASYTIER_CONFIG_FILE 指向 toml（ro，变量驱动挂载跟随）；其余卷。
- ET 就绪判据：tun IP（toml 匹配）+ 局域网发现 + ping≥1 通（plan §3）。
- 凭据零入库零回显：真值只落 gateway-net.yaml（gitignore）。
