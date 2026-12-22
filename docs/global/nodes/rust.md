# Dockerfile.rust

| 项 | 值 |
|---|---|
| FROM | core |
| 职责 | Rust 工具链 |
| tag | stable / stable-<yyyymmdd>（retain 3） |
| 体积策略 | rustup minimal profile（不带 docs/rls），工具链装后清缓存 |
| 来源映射 | 吸收 docker/ubuntu24.04/Dockerfile.rust（USTC 镜像 + USE_CN_MIRROR → ARG 化） |
| 状态 | 待需求方核对 |

## 装什么
- rustup（ARG RUSTUP_PROFILE=minimal）+ stable 工具链
- cargo 全局源配置（镜像 ARG，默认官方）

## 冒烟
- rustc --version && cargo --version
