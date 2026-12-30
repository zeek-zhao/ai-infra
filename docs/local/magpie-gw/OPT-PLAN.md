# magpie-gw：compose 运行机制排查 + make env 单源 + --ensure-key0 退役 + .env 归位 + README 全量改写 + 冗余清理 + 七命令保证（方案 v0.1）

> 形态：草稿（零代码改动方案轮——需求方确定后实施）
> 现状基线：origin/main@75564eb（compose 薄层+F1-F8 已合入；活部署 Up healthy+卷在位）
> 参照：需求方七项（2026-12-30）；标准命令流=config/env/up/check/reload/logs/down（七命令）

## 一、compose 与 Makefile 运行机制重合冲突排查（部署链/渲染链/播种链）

### 1.1 三链分工矩阵（现状实证）
| 链 | compose 承担 | Makefile 承担 | 判定 |
|---|---|---|---|
| 部署链 | 容器生命周期（up -d/down/网络 external/卷声明/restart/命令覆盖） | env 渲染→network create→OVR(ports+command) 生成→compose 调用→等待探活 30s | 无重合——compose=编排执行器，Makefile=编排装配器 |
| 渲染链 | --env-file 消费 .env（变量插值进主文件） | yaml-vars 渲染 .env + up 内 eval 二次读同一渲染（shell 变量供播种钩子） | **重合（设计内）**：同一 yaml 渲染两路消费（shell=播种/输出；compose=容器）——同源无双源漂移，非冲突 |
| 播种链 | 无能力（compose 无 post-start 钩子语义） | seed-provider.py+seed-gateway-keys.py（up/reload 内） | 无重合 ✓ |
| 日志链 | compose logs -f | 现 logs=compose logs -f ✓ 已委托 | 无重合 |
| 销毁链 | compose down（容器/网络） | 卷删除（compose down 不删卷——销毁语义=需求方拍板） | 无重合 ✓ |

### 1.2 冲突点扫描结论
- **无实质冲突**。唯一风格点：down/logs 直写 `docker compose -f …` 未走 $(COMPOSE) 变量（up 用了）——统一化小改（实施清单 I1）。
- **双读说明**：up 的 eval（shell）与 --env-file（compose）读同一渲染数据——零代码轮确认非缺陷；若嫌双读，实施轮可让播种钩子改读 .env（grep 提取）——列为可选项 I2（拍板）。

## 二、make env 产出盘点（双文件问题与 PORTS 归一）

### 2.1 产出盘点（实证）
| 文件 | 生成者 | 时机 | 性质 |
|---|---|---|---|
| .env | make env（yaml-vars --env-file，0600） | 显式 | compose 变量源（渲染产物，gitignore） |
| compose/docker-compose.ports.yml | make up（内联生成） | 每次 up（幂等重生成） | 动态 override（渲染产物，gitignore） |

### 2.2 双文件必要性判定
- **必要**：compose 主文件 ports 段为静态列表——mapping key 不支持 .env 变量插值，多映射（1:1/回环/换号混合）只能经 override 文件承载（devbox-dsh/gateway 同款先例）
- **非双源**：两者同出自 magpie-gw.yaml（唯一源）；ports.yml=渲染缓存性质
- **归一定案（PORTS 形态）**：用户接口唯一=`.env PORTS`（空格分隔 token；裸数字=1:1 展开/回环/换号/完整右值兼容——现状已实现）；ports.yml=纯内部产物（up 幂等重生成、gitignore、头注「勿手改」）
- 实施项 I3：ports.yml 头注加「自动生成勿手改」（现状无头注——本次实测生成内容正确）

## 三、--ensure-key0 删除方案（flag 及相关分支全移除）

### 3.1 现状
seed-gateway-keys.py 双模式：`--ensure-key0 <config>`（key 留空→生成写回）/ `<config> --name <容器>`（播种）。Makefile env 调用 flag 形态。

### 3.2 删除方案（flag 消失、语义保留）
| # | 改动 |
|---|---|
| K1 | 模式判定改为「参数形态」：argv 仅 1 项=config → ensure-key0 语义（首条 key 空则生成写回+打印一次）；argv 含 --name → 播种语义。flag `--ensure-key0` 字面删除 |
| K2 | F6 白名单逻辑随 ensure-key0 分支删除（该分支不复存在）；播种分支保留 --/- 前缀防御 |
| K3 | Makefile env 调用改 `python3 $(SEED_KEYS) $(CONFIG_YAML)`；GENERATED 文案分支保留 |
| K4 | README/help 中 --ensure-key0 字样清零（gateway_keys 注释改「留空=make env 自动生成并写回」） |

## 四、.env 移 compose/ 目录（引用就近）

| # | 改动 |
|---|---|
| E-a | deploy/yaml-vars --env-file 输出路径：cfg 目录 → cfg 目录/compose/.env（与 docker-compose.yml 同目录就近） |
| E-b | Makefile ENV_FILE ?= $(CURDIR)/compose/.env；up 内 grep IMAGE/端口两处、down 卷提取、check compose config 引用同步（引用扫描清单：Makefile 5 处/compose/.gitignore 已含 .env ✓/README 无路径引用 ✓） |
| E-c | .env 旧位置残留迁移：实施轮一次性 mv（本地部署态） |

## 五、README 全量改写方案（七命令流 · mcp-gw 形态）

### 5.1 形态
每命令一节（做什么/前置/预期输出原文/排障）+ 总览表 + 接入手册（网页 ?k/API Bearer/插件管理/gateway key 声明）+ 端口与暴露（PORTS 全形态表）+ 测试（bats ①~⑦）+ CI 域注记（build/detect/prune 交互形态）。

### 5.2 七命令提纲（certs 处置见 §六 R-11）
| 命令 | 做什么 | 预期输出（要点） | 排障 |
|---|---|---|---|
| config | sample→yaml 初稿 | 已存在/已生成提示 | — |
| env | ensure-key0（无条件首条生成写回）+渲染 .env 0600 | 已渲染路径+GENERATED 提示 | yaml 语法错→stderr |
| up | compose up+网络+OVR+等待探活+播种+地址/curl+发布实态 | 网关就绪+已发布/零暴露+地址 | ghcr 登录提示/网关未就绪 tail |
| check | compose config/镜像/端口一致性/网关/API 断言 | 各节 ✓ | 断言失败带响应首段 |
| reload | env+up --force-recreate 全链重建 | reload 完成 | 同 up |
| logs | compose logs -f | — | — |
| down | compose down+卷删除（销毁警示） | 已清 ✓+down 态提示 | 占用→保留现场提示 |

## 六、冗余过时代码+注释清除（逐项+删除清单）
| # | 项 | 建议 |
|---|---|---|
| R-a | down/logs 直写 docker compose 未走 $(COMPOSE)（风格不一致） | I1 统一 |
| R-b | down 卷提取 sed 管道（改 yaml-vars eval 形态统一读法） | I2 实施 |
| R-c | ports.yml 无头注 | I3 加「自动生成勿手改」 |
| R-d | yaml-vars render_vars name 键（yaml 无 name 键→恒默认 magpie-gw-gw 双绑冗余） | 保留（向前兼容）或删——拍板 |
| R-e | seed-gateway-keys.py F6 白名单分支（K1/K2 重构后随 --ensure-key0 分支消失） | 随 K 删除 |
| R-f | README「八命令」计数 vs 实际七命令+certs 辅助 | 改写时统一口径（七命令流+certs 辅助注记） |
| R-g | docs/local/magpie-gw/ 两份历史 plan 文档 | 保留（档案） |
| R-h | bats GW_PORT/18325 固定值 | 维持（前轮记录） |
| R-i | certs 目标（七命令外辅助） | 保留占位（TLS 后置）——需求方七命令不含 certs ✓ 不删 |
| R-j | compose/.gitignore 的 ports.yml 名与 Makefile OVR 名 | 一致 ✓ |

## 七、七命令功能保证（实施轮验证矩阵——全绿标准）
| 命令 | PASS 标准 |
|---|---|
| config | 幂等不覆盖+提示 |
| env | .env（compose/.env）0600+compose config ✓+ensure-key0 无条件语义（首条空→生成写回打印） |
| up | Up healthy+docker port=声明映射+播种验证+地址/curl 输出 |
| check | compose config/镜像/端口一致性/网关就绪/API 断言 全节 ✓ |
| reload | --force-recreate 全链重建+check 复绿 |
| logs | 非空快照 |
| down | 容器/网络/卷零残留+销毁警示+down 态提示 |
+ bats ①~⑦ 全量 + 幂等重跑（注册清单计数不变）——全部原文进交付报告。

## 八、实施轮改动汇总预估
Makefile（env/up/down/logs/check 七处+变量区）/deploy/yaml-vars（--env-file 路径+ensure-key0 内联化+check-ports 保留）/deploy/seed-gateway-keys.py（模式重构）/compose/.env.example（删）/README.md（全量改写）/compose/.gitignore（核对）。零新增文件。
