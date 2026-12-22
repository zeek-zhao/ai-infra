# Dockerfile.mirror.magpie

| 项 | 值 |
|---|---|
| 形态 | stub Dockerfile：FROM ghcr.io/yetone/magpie:<定版tag> + LABEL（源/digest/同步日期），无加工 |
| 同步 | nightly crane copy → ghcr.io/zeek-zhao/ai-infra/mirror.magpie:stable / stable-<yyyymmdd> |
| 上游 digest | 待首跑实测锁定（ai-infra 登记值 sha256:53480f94… 为参考） |
| 用途 | 上游官方 magpie 件；与其他 mirror 同构同命名（需求方 2026-12-23 指定） |
| 与 magpie-gw 关系 | 双轨：mirror.magpie 恒存在；Dockerfile.magpie-gw（FROM base 自建）仅当实测官方镜像升级不能备份/保留数据时启用 |
| 状态 | 只放仓，不做使用侧开发 |
