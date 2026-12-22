# Dockerfile.node

| 项 | 值 |
|---|---|
| FROM | core |
| 职责 | Node.js 工具链（系统位安装；用户升级走 runtime 卷内 nvm） |
| tag | stable / stable-<yyyymmdd>（retain 3） |
| 体积策略 | SHASUMS256 校验直装 tar.xz（不经 nvm 双份），npm 缓存即装即清 |
| 来源映射 | 吸收 docker/ubuntu24.04/Dockerfile.tool 的 nvm/Node 段 |
| 状态 | 待需求方核对 |

## 装什么
- Node.js NODE_VERSION=22（官方 dist，校验和强制）
- npm 内置；pnpm、yarn（npm -g）
- nvm 模板 v0.39.7 → /opt/ai-infra/skel/nvm（devbox-base 首启拷入用户 HOME）

## ARG
- NODE_VERSION=22 / NVM_VERSION=v0.39.7 / NPM_REGISTRY（默认官方）

## 冒烟
- node --version && npm --version
