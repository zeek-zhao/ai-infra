# Dockerfile.sources

| 项 | 值 |
|---|---|
| FROM | base |
| 职责 | 源配置层：apt/pip/npm/go 镜像源全 ARG 化 + locale/时区 |
| tag | stable / stable-<yyyymmdd>（retain 3） |
| 体积策略 | 只加配置与 locales（en_US.UTF-8 一项），deb822 与传统 sources.list 双兼容 |
| 来源映射 | 吸收 docker/ubuntu24.04/Dockerfile.base 的 USTC 源逻辑（去硬编码） |
| 状态 | 待需求方核对 |

## 装什么
- locales（locale-gen 仅 en_US.UTF-8）、ca-certificates、tzdata

## ARG（默认官方源，构建时按需覆盖）
- APT_MIRROR（""=官方；可选 USTC/aliyun/tencent）
- PIP_INDEX_URL / NPM_REGISTRY / GOPROXY

## ENV
- TZ=Asia/Shanghai、LANG=en_US.UTF-8
- /etc/pip.conf、/etc/npmrc、/etc/goproxy.env 写入全局源
