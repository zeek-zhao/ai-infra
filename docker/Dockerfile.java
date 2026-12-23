# docker/Dockerfile.java —— Java 层（D26：单 JDK 最新稳定，apt 探测 25 有则 25 否则 21，headless）
# BUILD_BASE_REF：CI 传上游 registry digest ref（D4 不重编；D23 ci-only）；本地缺省=登记制品 tag
ARG BUILD_BASE_REF=ghcr.io/zeek-zhao/ai-infra/core:stable

FROM ${BUILD_BASE_REF}

ARG GRADLE_VERSION=9.2.0
ARG MAVEN_VERSION=3.9.12

# 单 JDK 探测安装（25 优先，失败回退 21；headless；D26）
RUN export DEBIAN_FRONTEND=noninteractive; \
    mkdir -p /usr/share/man/man1; \
    apt-get update \
    && { apt-get install -y --no-install-recommends openjdk-25-jdk-headless \
         || apt-get install -y --no-install-recommends openjdk-21-jdk-headless; } \
    && rm -rf /var/lib/apt/lists/* \
    && java -version 2>&1 | head -1

# gradle / maven（官方发行 tarball，ARG 定版）
RUN curl -fsSL "https://services.gradle.org/distributions/gradle-${GRADLE_VERSION}-bin.zip" -o /tmp/gradle.zip \
    && unzip -q /tmp/gradle.zip -d /opt \
    && ln -sf /opt/gradle-${GRADLE_VERSION}/bin/gradle /usr/local/bin/gradle \
    && rm -f /tmp/gradle.zip \
    && curl -fsSL "https://archive.apache.org/dist/maven/maven-3/${MAVEN_VERSION}/binaries/apache-maven-${MAVEN_VERSION}-bin.tar.gz" | tar -xz -C /opt \
    && ln -sf /opt/apache-maven-${MAVEN_VERSION}/bin/mvn /usr/local/bin/mvn

# 冒烟自检
RUN java -version 2>&1 | head -1 && gradle --version | grep Gradle && mvn --version | head -1
