# gateway-net —— 两网络服务纯网络方案（tailscale / easytier）

> 范围边界：gateway-net=纯网络准备与维持；caddy 与 discover 归 gateway-app 域（零涉及）。
> 权威文档：docs/design.md（架构/规范/文件列表/输入输出/凭据来源）/ docs/plan.md（阶段/判据/验证）/ docs/dual-mode-test-plan.md（双模式并发）/ docs/report-compose-plan.md（报告页方案）。

## 快速开始（八命令流）

```bash
make config   # 复制 gateway-net.sample.yaml → gateway-net.yaml（单源模板）
#   ↑ 按逐项注释填写凭据（来源见 design.md §7；实件 gitignore 零入库）
make env      # compose/.env 渲染（渲染产物零手工编辑）
make env-host # host 实例（B）.env.host 渲染
make up       # A（shared）起 + 两门核备 + 状态表
make up-host  # B（host）起
make check    # ts/et 探针+LAN 门+总检汇总
make reload / make reload-host   # 凭据/配置改后热生效
make down / make down-host       # 停容器（卷内产物保留）
make logs / make logs-host       # 日志跟随
make certs / make certs-host     # 证书制备（SAN 按 toml 匹配值）
```

## 单服务操作（per 服务 Makefile——supervisorctl -c 独立 conf）

```bash
cd services/tailscale && make restart   # start/reload/stop/restart/check
cd services/easytier && make check      # et-check
```

## 模式切换（shared 默认 / host override）

```bash
make up-host   # B 实例（host 形态，容器/卷 distinct）
```

## 纪律速记

- 产物零本地目录：全部入卷 gateway-net-data（runtime/ 已裁撤——design §4.3）。
- 首启指引：卷新建（卷/容器新创）=状态重置——TS 重新 join+新 join IP 为预期（非故障）；setup 异步落盘窗口内状态表显示「setup 进行中」为正常，≤180s 轮询自动收敛。
- 配置单源模板：sample → gateway-net.yaml → .env 渲染（零 .env.example）。
- 挂载唯一 bind：EASYTIER_CONFIG_FILE 指向 toml（ro，变量驱动挂载跟随）；其余全卷。
- ET 就绪判据：tun IP（toml 匹配）+ 局域网发现 + ping≥1 通（plan §3）。
- 凭据零入库零回显：真值只落 gateway-net.yaml（gitignore）。
