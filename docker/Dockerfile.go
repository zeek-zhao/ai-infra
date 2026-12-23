# docker/Dockerfile.go —— Go 层（D26：probe 最新 stable 实测 go1.27.5；tgz 直装 + SHASUMS 校验）
# BUILD_BASE_REF：CI 传上游 registry digest ref（D4 不重编；D23 ci-only）；本地缺省=登记制品 tag
ARG BUILD_BASE_REF=ghcr.io/zeek-zhao/ai-infra/core:stable

FROM ${BUILD_BASE_REF}

ARG GO_VERSION=1.27.5
ARG GO_ARCH=linux-amd64

RUN curl -fsSL "https://dl.google.com/go/go${GO_VERSION}.${GO_ARCH}.tar.gz" -o /tmp/go.tgz \
    && printf '%s  /tmp/go.tgz\n' "$(curl -fsSL "https://dl.google.com/go/go${GO_VERSION}.${GO_ARCH}.tar.gz.sha256")" | sha256sum -c - \
    && rm -rf /usr/local/go \
    && tar -C /usr/local -xzf /tmp/go.tgz \
    && rm -f /tmp/go.tgz
ENV PATH=/usr/local/go/bin:$PATH \
    GOPROXY="https://proxy.golang.org"

# 冒烟自检
RUN go version
