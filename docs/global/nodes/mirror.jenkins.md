# Dockerfile.mirror.jenkins

| 项 | 值 |
|---|---|
| 形态 | stub Dockerfile：`FROM docker.io/jenkins/jenkins:lts-jdk21` + LABEL（源/上游 digest/同步日期），**无任何 RUN/COPY 加工** |
| 同步 | nightly crane copy → ghcr.io/zeek-zhao/ai-infra/mirror.jenkins:stable / stable-<yyyymmdd> |
| retain | 3（同全局） |
| 上游 digest | 待首跑实测锁定，写回 image-registry.yaml |
| 用途 | Jenkins CI 服务端（官方 LTS+JDK21） |
| 状态 | **只同步不使用维护**（D10）：账号/密码/端口/插件等运行配置全部归部署侧（compose+种子），本镜像不背 |
