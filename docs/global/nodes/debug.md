# Dockerfile.debug

| 项 | 值 |
|---|---|
| FROM | core |
| 职责 | 调试工具集（从 core 移出的体积承担者；只给排障场景组合，不进 toolchain 默认） |
| tag | stable / stable-<yyyymmdd>（retain 3） |
| 体积策略 | 独立层：需要排障才叠加，日常镜像不背体积 |
| 来源映射 | docker/ubuntu24.04/Dockerfile.cpp 的 gdb/valgrind/clang 系 + base 的监控件 |
| 状态 | 待需求方核对 |

## 装什么（建议清单，请核对增删）
- gdb、valgrind、strace、ltrace、lsof、ncdu、htop、iftop、iotop、nmon、atop、sysstat(sar)、tcpdump
- clang-format / clang-tidy（代码检查；若归 cpp 场景可移出）

## 待确认
- tcpdump 需要 CAP_NET_RAW，容器场景是否常用
