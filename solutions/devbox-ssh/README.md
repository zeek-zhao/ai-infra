# solutions/devbox-ssh —— devbox-ssh 方案（SSH+ttyd+FileBrowser 三服务调试工作区）

> compose 形态一键工作区：SSH（公钥/密码）+ Web 终端（ttyd）+ 文件浏览（FileBrowser），
> 默认零暴露（容器间容器名直连），调试暴露一行配置。

## 部署（三步）

```bash
make config          # 1) 从 devbox-ssh.sample.yaml 生成 devbox-ssh.yaml（已存在不覆盖）
# 2) 填写 devbox-ssh.yaml（逐项注释；部署态不入公开仓——备份走私有仓）
make env             # 3a) .env 同源渲染（yaml → yaml-vars → .env，0600 不入库；
#                        PUID/PGID auto=宿主 id -u/-g；路径归一 runtime/）
make up              # 3b) compose 薄层部署（certs+env 自动前置；ports 多映射 override
#                        动态生成；三服务就绪等待+VER 探针+宿主横幅）
```

- 双链并列：`make up`（推荐，含就绪等待/横幅）与纯 compose 链
  `docker compose -f compose/docker-compose.yml --env-file .env up -d`（可加
  `-f compose/docker-compose.ports.yml`）等价——同一 .env/同一样本模板。
- 数据目录：`runtime/` 全 bind 归拢（`work`/`dev-home`）——用户自管 git 备份仓根；
  named volume 为 make 链遗留形态（compose 形态拒绝，`make env` 报错引导；旧卷迁移
  命令见 sample volumes.home 注释）。

## 访问

| 服务 | 容器内 | 认证 |
|---|---|---|
| SSH | 22 | 公钥（make certs 自动注入）+ 密码（`user_password` 非空时启用；默认空=不启用——P0 对齐 devbox-dsh #123） |
| ttyd Web 终端 | 7681 | 无（容器内网使用） |
| FileBrowser | 8081 | 无（--noauth；仅容器网内使用） |

- **默认=内部端口零暴露**：宿主不出任何端口（与 devbox-dsh 端口互斥自然消除）；访问走
  容器间网络容器名直连（`ssh dev@devbox-ssh`、容器网内 `http://devbox-ssh:7681/8081`）
  或经 gateway 反代。
- **调试暴露=用户手动开映射**（自选空闲宿主端口）：
  1. yaml `ports: {"<自选空闲宿主端口>": 22, …}`（或 compose 形态改 .env `PORTS=`）
  2. `make up` 生效（compose 链自动生成 ports override）
  3. 映射前冲突自查：`make check` 5/6 宿主端口冲突检测（本容器已发布端口自动豁免）
  - 示例（示例值非定版）：`ports: {"12222": 22, "17681": 7681, "18081": 8081}` →
    `ssh -p 12222 dev@<宿主IP>`；`http://<宿主IP>:17681`；`http://<宿主IP>:18081`
- **互斥注记**：原拍板映射 2222:22 / 7681:7681 / 8081:8081 与 devbox-dsh 在跑部署同名
  宿主端口互斥（2026-12-30 裁决：默认零暴露，互斥自然消除；调试暴露自选空闲端口）。
- 登录后工作区：`/work`（`~/work` 入口）；Web 终端直接落在 `/work`。

## Plus 调试形态

yaml（或 .env）`image` 切 `ghcr.io/<ORG>/ai-infra/devbox-ssh-plus:stable` =
SSH 精简 + debug 工具集（gdb/strace/lsof/htop/valgrind/sysstat；tcpdump 待镜像层补装）。
`make env && make up` 即切换；bats ⑯⑰ 自动启用（ssh 形态自动 skip）。

## 挂载形态（v4，沿 devbox-dsh）

- `services/` = 部署期服务编排唯一事实源：`entrypoint.sh`（参数化归一入口）+
  `supervisord-main.conf`（主配 include）+ `sshd.conf` / `ttyd.conf` / `filebrowser.conf`
- 运行态 bind 装配（镜像内零 devbox-ssh 烘焙——Dockerfile RUN 硬断言）：
  - `services/entrypoint.sh` → `/usr/local/bin/entrypoint.sh`（覆盖基座入口——基座镜像
    自带通用入口，双实现并存为设计使然：基座=通用 dev/1000 归一；方案版=PUID/PGID/
    dev_user 参数化，运行态覆盖接管）
  - `services/supervisord-main.conf` → `/etc/supervisor/supervisord-ssh.conf`
  - `services/*.conf` → `/etc/supervisor/conf.d-ssh/`（隔离于基底 conf.d）
- 版本匹配注意：镜像=环境本体；行为全由 `services/` 挂载决定——改 `services/` 后重新
  `make up` 即生效（无需等镜像）；改 Dockerfile/层内容需 CI 重建镜像；大版本升级镜像回归
  `make test` 全量。**旧部署（烘焙 conf 形态）需 `make down && make up` 重建一次**（挂载
  形态接管）。
- 数据持久：`runtime/work`（=/work=同路径）、`runtime/dev-home`（=HOME）——重建容器数据
  不丢；named volume 旧卷迁移命令见 sample `volumes.home` 注释。

## 排障

- 服务编排通道：`docker exec devbox-ssh supervisorctl -c /etc/supervisor/supervisord-ssh.conf status`
  （主配含 unix_http_server 0700 + include conf.d-ssh；三服务应全 RUNNING）
- 容器日志：`make logs`（entrypoint 状态行含容器 IP/工作区属主/服务清单）
- 横幅：`make up` 末尾两行=容器 IP/登录用户/工作区 + 服务端口与宿主映射实际状态
- 预检：`make check`（docker/yaml/镜像/端口冲突/挂载权限一致硬检测/运行态体检）
- 常见问题：
  - `make env` 报 volumes.home named volume → compose 形态请用宿主路径（runtime/dev-home）
  - 端口冲突 → check 5/6 如实 FAIL（本容器已发布端口自动豁免）
  - ttyd 页面不可操作 → 确认镜像 ≥ 横幅精简版（ttyd --writable 已随镜像固化）
  - 密码登录不生效 → `user_password` 为空即未启用；填写后 `make env && make up`

## 结构

`compose/`（docker-compose.yml+.env.example+.gitignore）｜`deploy/yaml-vars.sh`（配置解析，
完全自包含——不引用方案目录外任何文件）｜`services/`｜`tests/`（bats ①-⑲ + ttyd WS 探针）｜
`TESTING.md`（用例套件说明）｜`CHANGES.md`（变更史）｜`devbox-ssh.sample.yaml`（最全配置样例）
