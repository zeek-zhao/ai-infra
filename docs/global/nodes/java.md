# Dockerfile.java

| 项 | 值 |
|---|---|
| FROM | core |
| 职责 | JDK + 构建工具 |
| tag | stable / stable-<yyyymmdd>（retain 3） |
| 体积策略 | 用 headless 变体（openjdk-17-jdk-headless / openjdk-21-jdk-headless）省 GUI 依赖；Gradle/Maven 发行包装后删档 |
| 来源映射 | 吸收 docker/ubuntu24.04/Dockerfile.base 的 JDK 段 + Dockerfile.java 的 Gradle/Maven 段 |
| 状态 | 待需求方核对 |

## 装什么
- openjdk-17-jdk-headless（17.0.21）、openjdk-21-jdk-headless（21.0.13），update-alternatives 共存
- Gradle（ARG，24 谱系 8.9）、Maven（ARG，24 谱系 3.9.11；下载源三级回退逻辑保留）
- 阿里云仓库镜像配置（settings.xml/init.gradle 模板，进 runtime 种子）

## 待确认
- 双 JDK 共存还是默认单版本（体积差 ~200MB）
