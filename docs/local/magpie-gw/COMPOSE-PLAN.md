# magpie-gw：compose 化方案 + 文档优化 + 冗余清理清单（草稿 v0.1）

> 形态：已实施（需求方拍板 A-D 全落：A=override 文件形态/B=TLS 本轮不做/C=USAGE 并入 README/D=prune 三脚本合一 scripts/prune-tags.py）
> 产出物：`compose/docker-compose.yml` + `compose/.env.example` + `compose/.gitignore`（样本草稿）+ 本文档
> 参照：solutions/devbox-dsh/compose（bridge 形态先例）/ solutions/gateway/compose（host 形态）/
>       docs/local/devbox-dsh/COMPOSE-PLAN.md（方案文档先例）/ solutions/mcp-gw/USAGE.md（USAGE 先例）
> 日期：2026-12-30
> 现状基线：origin/main（magpie-gw=七目标 Makefile+sample+deploy-args+seed+bats ①~⑦；官方镜像直跑默认+自建 stable 三 tag）

## 一、compose 样本设计

### 1.1 参数盘点（全 env 化清单——magpie 现状逐项）
| 类别 | 参数（.env） | 来源（magpie-gw.yaml 唯一源） | 现状盘点 |
|---|---|---|---|
| identity | COMPOSE_PROJECT_NAME/CONTAINER/NETWORK/RESTART_POLICY | yaml network/restart | 现状=ai-infra-net+unless-stopped ✓ |
| image | IMAGE | yaml image | **自建 stable 为默认**（v2.2.0 转正）：`ghcr.io/<ORG>/ai-infra/magpie-gw:stable`；digest 锁定形态=nightly 检测注入的 `@sha256:` 或锚点 tag `stable-magpie-v<官方版本>`（注释三形态）；官方回退=ghcr.io/yetone/magpie:latest |
| 网关地址 | MAGPIE_ADDR | yaml gateway_addr | 现状 0.0.0.0:3425（官方默认）✓ |
| 面板 | MAGPIE_WEB_KEY | gateway_keys 首条声明值（统一口径） | 现状=deploy-args env-file 注入 → compose 化改 .env 直注（env-file 临时文件机制退役） |
| 暴露 | PORTS | yaml ports（注释态 1:1 预设） | 空=零暴露默认（3425/3430 仅 expose）；非空=动态 override compose/docker-compose.ports.yml（devbox-dsh 同款，make up 生成） |
| backend | BACKEND_API_ENDPOINT/BACKEND_API_MODEL/BACKEND_API_KEY | yaml backend_api | provider 播种源；**key 纪律**：.env 0600 gitignore（sample key 纪律范本对齐——值仅本地） |
| gateway_keys | GATEWAY_KEY_NAME/GATEWAY_KEY_VALUE（首条）+ 可选 JSON | yaml gateway_keys | seed-gateway-keys.py 播种钩子消费（声明式幂等语义不变） |
| 数据 | MAGPIE_DATA_VOLUME=magpie-gw-config | yaml volume | **选型：命名卷保留**（官方件 /config 卷语义+既有部署延续；插件/Bun 缓存/数据全在 /config 单卷内——现状盘点：/config/magpie/plugins=/config/home(.bun)/providers/keys/usage 单卷承载，镜像内另烘焙 /usr/local/bin/bun 不占卷）。devbox-dsh 的 bind runtime/ 纯本地化形态为 devbox 用户数据自管特有，magpie 不沿用（可选 bind 形态注释保留） |
| 挂载 | 单卷 `/config` | yaml volume | 无额外挂载（官方件零上下文文件；services/ 依赖无） |

### 1.2 选型记录
- **配置唯一源不变**：`magpie-gw.yaml`（人工编辑唯一事实源）→ `make env` 经 magpie 自包含 yaml-vars 渲染生成 `.env`（compose --env-file 消费；0600 gitignore）——devbox-dsh 同构；**magpie 份 yaml-vars 自包含**=新增 `deploy/yaml-vars`（sh，PyYAML 读 yaml 输出 shell eval 片段），零共享依赖
- **两种形态并存**：`make up`（薄层=compose up + 播种钩子 + 输出增强，UX 不变）与 `docker compose --env-file .env up -d`（裸 compose，无播种）——用户二选一；播种（provider/gateway_keys）属 make 薄层钩子（seed-gateway-keys.py 保留复用）
- **provider/gateway_keys 播种**：薄层钩子经 stdin 注容器（key 零 argv 纪律保持）；BACKEND_API_* 与 GATEWAY_* 由 make env 渲染进 .env，up 时 `set -a; . ./.env` 供钩子读取
- **web 模式**：compose command 固定 `["web","--addr","0.0.0.0:3430","--no-open"]`？——**选型：不固定**，`MAGPIE_WEB_ENABLE` 渲染 command 差异走 docker-compose.ports.yml 同款动态 override 文件（web on/off 双形态）；或简化=web 常开（默认 true）以 command 写死——**拍板项 A**
- **MAGPIE_TLS_CERT/KEY**：现状 tls.enabled 机制保留（yaml tls→.env→override 文件挂载）——**拍板项 B**（或首轮不做 TLS，注释保留）

### 1.3 Makefile 瘦身映射（compose 链实施时的目标改造）
| 目标 | 现状 | compose 包装后 |
|---|---|---|
| config | 保留 | 不变 |
| env | 无（新增） | `deploy/yaml-vars` 渲染 .env（0600；BACKEND/GATEWAY/IMAGE/PORTS 全量） |
| up | docker run 拼装+等待+播种+输出增强 | 薄层：`docker compose --env-file .env up -d` + 等待探活 + provider/gateway_keys 播种钩子 + **输出增强保留**（带 key 网页地址/API curl——HOST_IP/端口从 .env/映射解析） |
| down | docker rm -f | `docker compose down`（卷保留 ✓） |
| logs | docker logs -f | `docker compose logs -f magpie-gw` |
| reload | provider/gateway_keys 重注册（exec 形态） | 保留现状钩子（compose 与编排器无关 ✓） |
| check | 预检+API 断言 | 保留 + 前置 `docker compose config -q` 校验 |
| certs | openssl（TLS 用） | 保留（TLS 拍板项 B 时生效） |
| deploy-args.py | docker run 拼装/预检/host-port/ensure-key0 | **退役候选**（见冗余清单 #1：职责迁移 compose+yaml-vars） |
| build/upstream-detect/prune | 不在 Makefile（CI 域） | **不变**——选型记录：构建/检测/清除三链留 CI workflows 域（nightly+dispatch），Makefile 只管部署链；交互形态=`gh workflow run`（help 注记） |

### 1.4 兼容性
- **既有部署迁移**：命名卷同名（magpie-gw-config）→ compose up 直接接管既有卷（providers/keys/plugins 保留）✓
- **web_enable 语义**：yaml web_enable=true（默认）→ .env MAGPIE_WEB_ENABLE=true → override 文件换 command——与现状 make up 等价 ✓
- **零暴露默认**：PORTS 空=无 -p；EXPOSE 3425/3430 声明+容器间互通 ✓（D29 不变）

## 二、文档优化清单（逐项：改写/合并/删除）
| # | 项 | 动作 | 说明 |
|---|---|---|---|
| D1 | solutions/magpie-gw/README.md 部署章 | **改写** | compose 链为默认部署形态（make env→make up）；现 docker run 链降级为"原理附录"或删除 |
| D2 | README 头注口径 | **改写** | "官方镜像直跑（不自建）"陈旧——v2.2.0 后=自建 stable 主形态（官方 latest 为基底回退），头注与自建段口径统一 |
| D3 | README 环境变量表 | **补写** | 增 gateway_keys/BACKEND_API/MAGPIE_WEB_KEY/PORTS 条目 |
| D4 | USAGE.md | **建议：并入 README**（拍板项 C） | magpie README 已是入口+测试一体手册；独立 USAGE 边际价值低（mcp-gw USAGE 是因接入面大）——若需求方要独立形态，照 mcp-gw 先例拆"接入手册"章 |
| D5 | docs/global/nodes/magpie-gw.md | **补写一行** | 部署形态补 compose（docs/global 属需求域——随下一次需求 PR，本方案轮不动） |
| D6 | docs/global/nodes/mirror.magpie.md | 不动 | 现状准确（nightly 放仓语义） |
| D7 | sample 注释 | **微调** | ports 节补"compose 链=PORTS env 同源渲染"一行 |

## 三、冗余删除清单（逐项+建议）
| # | 项 | 状态 | 建议 |
|---|---|---|---|
| R1 | solutions/magpie-gw/deploy-args.py | compose 化后职责全迁移（docker run 拼装→compose；host-port/端口归一→yaml-vars；ensure-key0→up 钩子） | **实施时退役删除** |
| R2 | Makefile 变量 GW_PORT/PROVIDER_ID/SEED_KEYS | 播种钩子仍用后两者；GW_PORT→.env 渲染 | 实施时清理 GW_PORT |
| R3 | 三件分叉 | **已落地（拍板 D）**：scripts/prune-tags.py 统一实现（--date-retain/--anchor-prefix/--anchor-retain 参数组合覆盖三形态；语义排序实测） |
| R4 | registry bases.magpie-upstream 注释陈旧（B2 二进制安装时代措辞 v0.1.7220） | 陈旧 | 更新为 digest 滚动语义注记 |
| R5 | registry bases.magpie-upstream.digest 滞后（cf68 vs 上游 1c357a…） | 陈旧 | nightly mirror-sync 恒 SYNC bug 伴生——修复后自动回写，或本批顺手更 |
| R6 | mirror-sync-run.py 对 magpie 条目恒 SYNC 不幂等（source 无 @sha256 比对恒不等） | 已知缺陷 | 与 R5 同源——修脚本比对逻辑（需求方已批"合 main 时统一处理"范畴） |
| R7 | docs/global/nodes/archaeology/ 历史档 magpie 条目 | 考古档 | 不动（档案纪律） |
| R8 | bats ⑤ 探针固定名/端口 18325 | 低 | 维持（前轮已列） |
| R9 | seed-gateway-keys.py config 读取 + compose 链 .env 渲染 | 双源风险？ | 无——yaml 唯一源→env 渲染产物，seed 改读 .env 注入值（实施时微调） |
| R10 | sample ports 注释块 vs compose PORTS env | 并存 | 保留（yaml=唯一源，PORTS=渲染产物——devbox-dsh 同构） |

## 四、验证方案（compose 链实施时）
1. `make env` → .env 生成（0600）+ `docker compose --env-file .env config` 校验通过
2. `make up` → 容器 up + /v1/models 探活 + provider/gateway_keys 播种 + 网页地址/API curl 输出
3. `docker port` 空（零暴露默认）→ PORTS 非空时映射生效
4. 网页 ?k / API Bearer 双探针（与 bats ② 一致语义）
5. `make check`（含 API 断言）+ bats ①~⑦ 全量回归
6. 幂等：up 二次 → 零重复注册（provider/gateway_keys 清单计数不变）

## 实施记录（2026-12-30）
- 拍板 A-D 全落（override 形态/TLS 不做/USAGE 并入 README/prune-tags 统一实现）
- 部署链 compose 薄层实施 + deploy/{yaml-vars,seed-gateway-keys.py,seed-provider.py} 归位
- PR #152（本方案）由主代理处置合入；实施 PR 见 feat/magpie-gw-ops-impl 链
