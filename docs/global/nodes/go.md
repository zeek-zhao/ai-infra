# Dockerfile.go

| 项 | 值 |
|---|---|
| FROM | core |
| 职责 | Go 工具链 |
| tag | stable / stable-<yyyymmdd>（retain 3） |
| 体积策略 | 官方 tgz 直装 /usr/local，装后删档；模块缓存不烘焙 |
| 来源映射 | 吸收 docker/ubuntu24.04/Dockerfile.tool 的 Go 段（studygolang 镜像 → ARG 化） |
| 状态 | 待需求方核对 |

## 装什么
- Go（ARG GO_VERSION，待定版——24 谱系为 1.22.5，cnb 侧 1.23）
- GOPROXY 走 sources 层全局配置

## 冒烟
- go version
