# devbox-dsh 使用指引（1、2、3 步骤式）

> 适用形态：v4 瘦身架构（镜像=干净基座+运行态挂载）；Linux 容器环境。
> 配置唯一源：`devbox-dsh.yaml`（由 `make config` 从 sample 生成；部署态不入库）。

## 0. 关键语义（先读）

- **token 易变**（未装认证插件形态）：dsh web 每次重启都会轮换访问 token——以 `make up` 横幅登录链接为准，勿收藏旧链接。**装 dsh-web-startup-auth 后（推荐）**：认证入口=用户名/密码会话（§4），token URL 全程无需接触。
- **插件激活顺序（D1）**：先在网页端配置 llm/credentials 等凭据，再批量安装插件——否则插件保持 pending 不激活（upstream 依赖注入语义；`dsh-plugins pending` 可观测）。
- **备份含敏感配置（C2）**：`cordis*.yml` 为 DSH 配置（可能含部署侧敏感字段）——CNB 备份仓**必须保持私有**；只备清单时用 `make backup-push BACKUP_ARGS=--exclude-config`。
- **挂载语义（A2）**：`services/` 目录与 `dsh-plugins`、`dsh_home`、sample 均为运行态 bind 挂载——脚本/配置修改即时可见（无需重建）；supervisor conf 变更需 `make reload` 或重建容器；entrypoint 变更需重建容器生效。
- **store**：dsh 自管 `$DSH_HOME/.pnpm-store`——位于 dsh_home bind 内=持久+dev 可写+构建/运行同源（v4 零预装下无外部 store 可错位）。

## 1. 首次部署

1. `cd solutions/devbox-dsh && make config` → 编辑 `devbox-dsh.yaml`：填强随机 `user_password`（勿用示例占位）、`filebrowser_root: [home, work]`（多目录形态）、确认 `dsh_home: dsh-home`（宿主备份源，gitignore 部署态）
2. `make up` → 预期横幅：四服务端口+带 token 登录链接+「干净基座」插件行（首次约 1-3 分钟）
3. `make check` → 预期 `[check] 全部通过`（含 dsh_home 权限一致硬检测）→ 浏览器打开横幅链接 → `<title>DeepSeek Harness`

## 2. 插件安装与使用

1. `make plugins ARGS="available"` → 25 项参考清单（单源=sample）；`make plugins ARGS="pending"` → 依赖服务等待形态取证
2. **网页端配置 llm/credentials**（D1 顺序）→ `make plugins ARGS="install dshmarket dsh-cnb"`（逐个/批量；已装 SKIP；FAILED 清单不阻塞可重跑）→ `make plugins ARGS="installed"` 断言
3. 网页端使用；**新装插件需重启 dsh web 生效**：`docker exec devbox-dsh supervisorctl -c /etc/supervisor/supervisord-dsh.conf restart dsh`（或重建容器）

## 3. 备份与恢复

1. 备份：`make backup-push` → 预期「快照 <ts> 已推送 CNB_BACK_GIT」；快照=`dsh-backup/<ts>/`（本地保留 5 份+远端 git 历史全量）；内容=插件清单（含 pnpm-lock.yaml）+cordis 配置；`BACKUP_ARGS=--exclude-config` 只备清单；`BACKUP_ARGS=--with-sessions` 附带会话数据（默认关）
2. 恢复：`make restore-pull` → 预期顺序「恢复前自动备份当前态（pre-restore 入仓）→ 最新快照 → restore → **dsh web 已重启（生效）**→ 恢复校验 diff 对照一致」；不一致项会明列缺失/多出并以非零码退出
3. 升级/回滚：`docker pull …:stable` → `make up`（**镜像变化时自动 backup-push 留档**；dsh-home bind 数据/插件/配置原样保留）→ 回滚=改 yaml `image` 指向旧 digest → `make up`（数据不动）

## 4. 远程访问认证（dsh-web-startup-auth，推荐安装）

- **安装（运行期装载，不烘焙——干净基座纪律保持）**：`make plugins ARGS="install dsh-web-startup-auth@latest"` → **重启 dsh web 生效**：`docker exec devbox-dsh supervisorctl -c /etc/supervisor/supervisord-dsh.conf restart dsh`
- **首次访问**：浏览器打开访问地址 → **注册管理员账号**（首访引导窗口）→ 登录；本机回环访问免登录；会话签名 cookie 默认 14 天（设置面板「远程&认证」可调 3–180 天档位，需求方 180 天口径在此设置）
- **双机制并存**：插件管登录/会话（用户名/密码；自动补发上游 dsh-auth cookie——token URL 无需接触）；`trusted_hosts` 管围栏 authority——authority+会话双条件并存
- **服务控制**：网页「远程&认证 → 服务控制」重启/停止 dsh web（supervisord 托管模式，退出码 75 拉起）；CLI 等效 `dsh web status|stop`
- **安全四坑**：
  1. **先注册后暴露**——首访注册窗口期内任何人可抢注管理员；LAN 部署先本机/内网完成注册再放开映射
  2. **gateway 反代必须转发真实 Host**——authority 围栏按 Host 匹配 trusted_hosts；网关改写 Host=绕过围栏语义（固定 Host 或校验）
  3. **HTTPS 建议**——`dsh web --tls-cert/--tls-key` 直连或 gateway TLS 终止；明文 HTTP 下凭据与会话 cookie 可被链路嗅探
  4. **明文 HTTP 仅限 LAN 可信环境**——公网直出务必 TLS+强密码+限流（插件内建每 IP 5 次/10 分钟+全局指数退避）
- **重启模式**：DZH 服务控制走 supervisord 托管（DSH_WEB_RESTART_MODE=exit，退出码 75 autorestart 拉起）——不采用自重启模式（会在 supervisord 外产生孤儿进程）

## 5. 访问信任白名单（trusted_hosts）

- **语义**：dsh web /api 围栏按 `authority + token` 双条件放行（实测机制：bind 地址恒放行；**未列 authority 即 forbidden**；authority=请求 Host 头字面值 host:port）
- **默认推导**：`trusted_hosts: []` 时渲染期自动推导 localhost/127.0.0.1/LAN_IP × 客户端可见端口（ports 映射宿主端口或 web_port）+ `gateway_authority`（如配置）；可在 yaml 增删
- **gateway 反代**：yaml `gateway_authority: "gw.example.com:443"` → gateway /devbox/ 路由透传 Host → authority 匹配放行；**严格一致性**：必须与 gateway 实际 Host 配置一致（防 Host 伪造绕过）
- **多插件未配置形态重建路径**（upstream 剪除毁损取证）：插件批量安装后未配置 llm/credentials 可能触发 upstream pending→exit-0 循环→manifest 剪除（package.json 清空+node_modules 消失）——重建=`make down && make up`（dsh-home bind 保留配置）+ `make plugins ARGS="install <清单>"` 重装，或先配凭据激活

## 5. 排障速查

- dsh web 状态/重启：`docker exec devbox-dsh supervisorctl -c /etc/supervisor/supervisord-dsh.conf status|restart dsh`
- 容器 IP/登录链接：`make up` 横幅或 `docker logs devbox-dsh | grep 登录链接`
- 容器内排障：`docker exec devbox-dsh dsh-plugins pending`（依赖等待取证）
- 就绪等待：首启播种/大 profile 场景最长 1200s（`make logs` 看进度）
