# Dockerfile.deploy-kit

| 项 | 值 |
|---|---|
| FROM | **base（需求方 2026-12-23：从 docker:27-cli 改为基于基础镜像）** |
| 全名 | ghcr.io/zeek-zhao/ai-infra/deploy-kit:<tag> |
| 职责 | 部署套件：问卷/渲染/拉起/自检统一入口，挂 docker.sock 管理业务容器 |

## 组成
- docker CLI：从 Docker 官方 apt 仓安装（26.04 ubuntu 仓无 docker-ce-cli，2026-12-22 实测；下载 docker-ce-cli deb 或官方仓库源）
- bash、git、python3、py3-yaml、openssl（core/sources 层复用）
- ai-infra 问卷/网关 CLI/自检脚本

## 端口
- 交互式运行（docker run -it），无端口
