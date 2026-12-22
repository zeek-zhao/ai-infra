# Dockerfile.base

| 项 | 值 |
|---|---|
| FROM | `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd`（ai-infra 2026-12-21 实测锁定） |
| 职责 | 全体系最底层底座：证书/时区/字符集 + UID/GID 约定 + core 函数库 |
| tag | stable / stable-<yyyymmdd>（retain 3） |
| 体积策略 | 极简：只装运行必需，python3/curl/git 等**故意不装**（基底缺失清单见 image-registry software_manifest） |
| 来源映射 | ai-infra common/base（继承） |
| 状态 | 待需求方核对软件清单 |

## 装什么
- ca-certificates、dash、bash、tzdata、locales（仅 C.UTF-8）
- COPY common/core → /usr/lib/ai-infra/core（函数库，非软件）

## ENV 约定
- PUID=1000 / PGID=1000 / TZ=Asia/Shanghai / LANG=C.UTF-8
- ENTRYPOINT ["/bin/sh","-c"]（dash）

## 不装什么
- python3、curl、wget、git、jq、tini —— 留给上层（core / feature）按需安装，缩小本层面积
