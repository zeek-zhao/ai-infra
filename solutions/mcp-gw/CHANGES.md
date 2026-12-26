# CHANGES —— mcp-gw 方案变更记录（TODO 性质归档；需求文档域口径更新的前置留档）

> 定位：本文件是方案目录内的变更说明归档（需求方 2026-12-26 拍板第 4 项）。
> `docs/global/nodes/mcp-gw.md` 属需求文档域，更新须走需求 PR——本文先行留档，
> 待需求 PR 时将下述口径迁入 nodes 文档并删除本条目。

## 2026-12-26 UID 固定 10001 → UID/GID 归一（T1）

| 项 | 变更前 | 变更后 |
|---|---|---|
| 运行身份 | Dockerfile `USER 10001`（固定，与宿主身份无对齐） | entrypoint PUID/PGID 归一（auto=宿主 id -u/id -g 部署侧探测；数值可配；非数值兜底 1000；PUID=0 显式 root 直跑防御）+ gosu 数值 uid:gid 降权 |
| 入口形态 | `ENTRYPOINT ["/usr/bin/tini", "--"]` + `USER 10001` | `ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]`（root 入口，entrypoint 内降权） |
| HOME | uid 10001 无 HOME 语义 | /home/mcp（属主随 PUID/PGID 归一） |
| 数据卷 | 无 /data 语义 | /data 持久化挂载点（属主归一；保留理由=容器内安装软件需持久化——需求方拍板复核项） |
| 动机 | — | 挂载权限一致性（规范 §2 硬性检测项）+ 宿主身份对齐 + 卷属主可控 |

- 影响面：`docker/Dockerfile.mcp-gw`、`docker/mcp-gw/entrypoint.sh`（新增）
- 验收：`solutions/mcp-gw/tests/mcp-gw.bats` 用例②⑧ + `features/mcp-gw/mcp-gw.feature` UID 归一/data 权限场景
- TODO（需求 PR）：nodes/mcp-gw.md「USER 10001 非 root；tini 入口」→「PUID/PGID 归一；tini+entrypoint 入口」
