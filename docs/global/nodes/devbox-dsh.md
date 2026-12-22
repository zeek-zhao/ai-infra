# Dockerfile.devbox-dsh（交付镜像）

| 项 | 值 |
|---|---|
| FROM | **devbox-ssh（精简版）** ⚠️ 对 ai-infra 现登记的变更：原为 FROM devbox-ssh-plus，需求方 2026-12-23 拍板改精简版 |
| 全名 | ghcr.io/zeek-zhao/ai-infra/devbox-dsh:<tag> |
| 职责 | DSH 应用差量层：@deepseek-ai/dsh 运行时 + DSH 配置 + Chrome/playwright（E2E）+ entrypoint 钩子 |

## 端口【标准端口｜宿主映射】
| 端口 | 服务 | 宿主映射 |
|---|---|---|
| 8080 | DSH Web 面板 | ❌ 经 gateway 反代 |
| 22 | SSH（继承精简版） | 宿主 8888 ✅ |

## 组成（继承 ai-docker 完成态参考）
- node:bookworm-slim builder：npm 解析 @deepseek-ai/dsh + pnpm 安装 + 插件清单
- Chrome + playwright-core 烘焙 /opt/e2e（构建期 headless 冒烟）
- settings.yaml / entrypoint.d 钩子 / versions.json
