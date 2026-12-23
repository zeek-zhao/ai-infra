# .github/ci —— CI 辅助脚本

| 脚本 | 用途 |
| --- | --- |
| `build-step.py` | 单制品构建+冒烟+推送封装（build-reusable 调用；PR 语境只测不推，D23） |
| `skip-check.py` | D4 不重编：input hash 基线（actions/cache）+ registry manifest digest 比对（M2）；PR 语境下游 skip |
| `preload.py` | gateway/mcp-gw 发行包预下载（版本单源=Dockerfile ARG） |

调用方：`.github/workflows/build-reusable.yml`（20 制品复用入口 `build.yml`）。
