# solutions/devbox-ssh —— devbox-ssh 方案（SSH+ttyd+FileBrowser 三服务调试工作区）

入口指引：`make config` → 填写 `devbox-ssh.yaml`（样例见 `devbox-ssh.sample.yaml`）→ `make up`；验证 `make check` / `make test`（bats ①…⑱）。

## v4 运行态挂载形态（沿 devbox-dsh；需求方拍板）

- `services/` = 部署期服务编排唯一事实源：`entrypoint.sh`（参数化归一入口）+ `supervisord-main.conf`（主配 include）+ `sshd.conf` / `ttyd.conf` / `filebrowser.conf`（每服务一文件）
- `make up` 运行态 bind 装配（镜像内零 devbox-ssh 烘焙——Dockerfile RUN 硬断言）：
  - `services/entrypoint.sh` → `/usr/local/bin/entrypoint.sh`（覆盖基座入口）
  - `services/supervisord-main.conf` → `/etc/supervisor/supervisord-ssh.conf`（CMD -c 经 make up 显式覆盖指向）
  - `services/*.conf` → `/etc/supervisor/conf.d-ssh/`（隔离于基底 conf.d）

## 风险注记（维护必读）

1. **镜像/挂载文件版本匹配**：镜像只含环境本体（工具链/omz/vim/LazyVim/filebrowser/ttyd）；行为全由 `services/` 运行态挂载决定。改 `services/` 后**重新 `make up` 即生效**（无需等镜像）；改 Dockerfile/层内容后需 CI 重建镜像。大版本升级镜像时回归 `make test` 全量。
2. **旧部署迁移**：挂载形态接管前部署的容器（镜像内烘焙 conf 形态）需 `make down && make up` 重建一次——make up 显式覆盖 entrypoint/CMD 并接管全部编排；不重建的旧容器继续按旧烘焙形态运行。
3. **supervisorctl 通道**：一律 `-c /etc/supervisor/supervisord-ssh.conf`（主配含 unix_http_server 0700 + include conf.d-ssh）。
4. **Plus 形态**：yaml `image` 切 `devbox-ssh-plus:stable`（+debug 工具集）；bats ⑯⑰ 自动启用、ssh 形态自动 skip。
