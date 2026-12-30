# TESTING —— devbox-ssh bats 功能实证套件

运行：`make test`（推荐——自动注入 devbox-ssh.yaml 变量）或
`DEVBOX_CONTAINER=devbox-ssh bats tests/devbox-ssh.bats`。

- 只读口径：不改变部署状态；临时 helper 容器（--network 同网 + --rm 即弃）承担
  ssh/sshpass/curl/python 探针——零暴露模式下宿主无法直达容器端口，探针从容器网络
  内部发起，同时实证「容器间容器名互通」。
- 特性门：镜像形态相关用例（⑬⑮ no-motd 段、⑯⑰ Plus、⑱ 零烘焙段）在旧镜像/非对应
  形态自动 `skip`（TAP `ok # SKIP`），对应镜像生效后自动全量。

| # | 用例 | 实证点 |
|---|---|---|
| ① | 容器常驻 | docker ps Up |
| ② | UID/GID 一致 | 容器 dev_user 对比宿主 id -u/-g（归一实证） |
| ③ | 三服务 RUNNING | supervisorctl -c 主配（sshd/ttyd/filebrowser） |
| ④ | SSH 公钥登录+执行 | whoami/id -u/echo ok（make certs 注入公钥） |
| ⑤ | omz 加载 | zsh -ic $ZSH_VERSION |
| ⑥ | vim/LazyVim | vim 版本 + ~/lazyvim starter 完整 |
| ⑦ | ttyd WebSocket 功能 | WS 实发命令回显（非仅页面 200；tests/ttyd-ws-probe.py） |
| ⑧ | FileBrowser API | login→resources 与挂载根一致 |
| ⑨ | HOME 可写 | touch+rm（~/） |
| ⑩ | 端口一致性 | docker port 与 ports 配置一致（零暴露断言/映射断言） |
| ⑪ | SSH 密码登录 | sshpass（user_password 非空才启用；空自动 skip） |
| ⑫ | work 工作区 | /work 可写 + ~/work 入口 |
| ⑬ | ttyd 启动目录 | /work（探针 pwd 断言） |
| ⑭ | FB 多目录 | symlink 农场并入根内（列表配置才触发） |
| ⑮ | 容器 IP 状态行 | docker logs（用户横幅在宿主侧 make up） |
| ⑯ | Plus 工具在位 | gdb/strace/lsof/htop/valgrind/sar 版本（tcpdump 缺口单列） |
| ⑰ | Plus 功能冒烟 | gdb/strace/lsof 功能实证 |
| ⑱ | 运行态挂载形态 | services×3 挂载/supervisorctl 通道/镜像零烘焙门 |
| ⑲ | compose 链形态 | compose 项目标签/.env/ports override 产物一致 |

配置矩阵（形变自动覆盖）：零暴露/映射、SSH/Plus、单根/多目录、直连 docker run（遗留
形态自动 skip）/compose 链。
