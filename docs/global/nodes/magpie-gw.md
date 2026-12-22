# Dockerfile.magpie-gw（自建候选 · 双轨）

| 项 | 值 |
|---|---|
| FROM | base（需求方 2026-12-23：改为基于基础镜像自建） |
| 全名 | ghcr.io/zeek-zhao/ai-infra/magpie-gw:<tag> |
| 触发条件 | **实测官方镜像升级不能备份/保留数据时启用自建**；保得住则仅用 mirror.magpie，本镜像闲置 |

## 自建内容（启用时）
- 基于 base + magpie 运行时（pip 安装或上游 wheel，版本锁定）
- 数据/配置全落 /data 卷（volume-init 初始化），升级=换镜像不换卷 → 天然保留数据

## 端口
| 端口 | 服务 | 宿主映射 |
|---|---|---|
| 3425 | API | ❌ 经 gateway 反代 |
| 3430 | 面板 | ❌ 经 gateway 反代 |

## 双轨关系
- mirror.magpie（上游官方件）恒存在，与其他 mirror 同命名同构
- 自建 magpie-gw 是否投产由数据保留实测结果决定（实现阶段验证，诚实性约束）
