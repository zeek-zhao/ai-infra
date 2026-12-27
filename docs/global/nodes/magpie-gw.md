# Dockerfile.magpie-gw（自建形态 · v2.2.0 转正）

| 项 | 值 |
|---|---|
| FROM | `ghcr.io/yetone/magpie@<digest>` 构建期锁定（BUILD_BASE_REF 注入；默认锁定 2026-12-26 实测值） |
| 全名 | ghcr.io/zeek-zhao/ai-infra/magpie-gw:<tag> |
| 状态 | **常态化投产**（需求方 2026-12-27 批准全套；05-镜像体系需求 §8） |

## 自建内容
- Bun（插件运行时预置 /usr/local/bin）
- 插件烘焙（构建期 plugin add + 冒烟断言清单全量）：6 npm 社区件
  `@magpie-community/{opencode-zen-free-auth,opencode-zcode-auth,opencode-workbuddy-auth,opencode-trae-auth,opencode-zed-auth,page-usage}`
  + mu-zi-lee/magpie-our-free-model（commit pin a069721，tarball 免装 git）
- 基底二进制继承官方（magpie --version 跟随官方最新稳定版）

## 三 tag（需求方拍板）
| tag | 语义 |
|---|---|
| stable | 滚动 |
| stable-<yyyymmdd> | 重建才有新日期（retain-3） |
| stable-magpie-v<官方版本> | 组件锚点（build-step.py magpie 特例；保留最新 1） |

## 每日检测与断裂防护
- `magpie-upstream-detect.yml`（cron 03:00 UTC）：官方 latest digest 变化 → build.yml dispatch 注入重建；不变 skip（schedule 仅默认分支生效——随 magpie-gw→main 合入值勤）
- 断裂防护：构建红 → baseline 不更新 → 旧 stable 不动（红不入库）→ 次日再探

## 端口
| 端口 | 服务 | 宿主映射 |
|---|---|---|
| 3425 | gateway API | ❌ 默认零暴露（ports: {} 可选 1:1）；经 gateway 反代 |
| 3430 | 网页面板 | ❌ 同上（web_enable: true 默认开） |

## 数据/插件持久化
- 官方件唯一数据面 /config 卷（providers/keys/plugins/usage）——升级=换镜像不换卷
- 插件烘焙落镜像 /config：全新命名卷首启继承；既有卷补装 `magpie plugin add --yes <名/路径>`

## 与 mirror.magpie 关系
- mirror.magpie 恒存在（nightly 放仓，D31 白名单）：官方件备源
- 自建 magpie-gw：官方基底+插件烘焙常态投产；官方 digest 变化由每日检测自动重建
