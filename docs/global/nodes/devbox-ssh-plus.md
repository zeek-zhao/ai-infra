# Dockerfile.devbox-ssh-plus ★大而全版（交付镜像）

| 项 | 值 |
|---|---|
| FROM | devbox-ssh + debug |
| 全名 | ghcr.io/zeek-zhao/ai-infra/devbox-ssh-plus:<tag> |
| 职责 | 排障/全栈场景：精简版 + 开发调试工具（gdb/valgrind/strace/clang 系） |
| 端口 | 无新增端口（与 devbox-ssh 相同：22/7681/8081/8082） |
| 对齐 | 与 ai-infra 文档 devbox-ssh-plus 同名；ttyd/FileBrowser 已上移至精简版（需求方 2026-12-23 拍板），本层仅剩 debug 差量 |
| 状态 | 待需求方核对 debug 清单 |
