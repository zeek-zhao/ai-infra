# magpie-gw：八命令标准流对齐 + .env 单源生成 + CI 修复 + 清理规整（方案 v0.1）

> 形态：草稿（零代码改动方案轮——需求方同意后实施；CI 取证只读已完成）
> 参照：需求方标准命令流（验收基准）/ solutions/devbox-dsh 同构形态
> 日期：2026-12-30
> 现状基线：origin/main（compose 薄层已实施；八目标 config/env/up/down/logs/certs/check/reload 全在位）

## 一、CI 错误诊断与修复方案（取证只读已完成）

### 1.1 取证结论
| 项 | 实况 |
|---|---|
| 失败 run | baseline workflow（main push 06:21:59Z，id 52694017381）——**static-lint job failure**；同提交 build workflow success（20 job 全绿，含 magpie-gw） |
| 失败步 | static-lint「BDD 结构断言集」内 **`prune-list keep-3 单测`** 断言 |
| 根因 | 拍板 D（prune 三脚本合一）删除了 `scripts/prune-list.py`，但 baseline.yml 静态断言集仍内嵌对旧脚本的离线单测（193-197 行：`python3 scripts/prune-list.py --tags …` → FileNotFound → 断言红） |

### 1.2 修复方案（实施轮改动点，精确到行）
baseline.yml 193-197 行的 prune-list 单测替换为统一脚本等价断言（keep-3 语义不变 + 增锚点用例）：
```python
# ── prune-tags 单测（统一脚本；keep-3/锚点语义与原 prune-list 等价 + §8 扩展）──
out = subprocess.run(['python3', 'scripts/prune-tags.py', '--tags',
    'stable,stable-20261225,stable-20261226,stable-20261227',
    '--date-retain', '3', '--mode', 'keep'], capture_output=True, text=True)
chk(out.returncode == 0 and out.stdout.strip().count('stable-2026') == 3, 'prune-tags keep-3 单测')
out2 = subprocess.run(['python3', 'scripts/prune-tags.py', '--tags',
    'stable-magpie-v0.1.7700,stable-magpie-v0.1.7760', '--date-retain', '0',
    '--anchor-prefix', 'stable-magpie-', '--mode', 'delete'], capture_output=True, text=True)
chk(out2.stdout.strip() == 'stable-magpie-v0.1.7700', 'prune-tags 锚点保留最新 1 单测')
```
（line ~161 的 `prune-tags.py in pr` 断言已在 compose 实施轮同步 ✓）

## 二、.env.example 删除 + .env 单源生成方案

### 2.1 现状
- `compose/.env.example` 存在（方案轮草稿产物）；`make env` 已实现「magpie-gw.yaml → deploy/yaml-vars → .env（0600 gitignore）」同源渲染
- 差距：yaml 缺席时 `make env` 直接失败（ensure-key0/yaml-vars 均要求配置文件在位）

### 2.2 方案
| # | 改动 |
|---|---|
| E1 | **删除 `compose/.env.example`**（单源纪律：模板信息已在 sample yaml 逐项注释承载，双模板=双源漂移面） |
| E2 | **make env 自动引导**：magpie-gw.yaml 缺席时先执行 make config 语义（cp sample）再渲染——`make env` 单命令即可从 sample 全链产出 .env（0600）；输出提示「yaml 已从 sample 引导生成，请按注释填写后重跑 make env」 |
| E3 | compose 头注/README 引用同步：删「cp compose/.env.example .env」指引 → 改「make env（从 magpie-gw.yaml 渲染）」；compose/.gitignore 不变（.env/ports.yml 持续忽略） |
| E4 | key 引导保留：gateway_keys 留空 → 自动生成写回 yaml+打印一次（现行 ensure-key0 语义不变） |

## 三、八命令标准流逐命令审计（验收基准对齐）

需求方命令流：config → env → up → check → reload（=重新 make up 全链重建）→ logs → down（移除容器和挂载卷）＋ certs（现役第 8 目标，TLS 后置注记）。

| 命令 | 现状 | 与验收基准差距 | 实施轮动作 |
|---|---|---|---|
| config | ✓ 在位（cp sample，幂等不覆盖） | 无 | 不变 |
| env | ✓ 在位（yaml→.env 0600） | yaml 缺席时失败 | **E2 自动引导** |
| up | ✓ 在位（compose up+播种+地址/curl 输出） | 无 | 不变 |
| check | ✓ 在位（compose config/镜像/网关/API 断言） | 无 | 不变 |
| reload | ⚠ 语义差 | 现行=provider/gateway_keys 热重注册（exec 形态）；**需求方定义=重新 make up 全链重建** | **改为 make up 全链重建语义**（up -d --force-recreate + 播种 + 输出；热重注册形态退役——需求方拍板口径为准） |
| logs | ✓ 在位（compose logs -f） | 无 | 不变 |
| down | ⚠ 语义差 | 现行=compose down（保卷）；**需求方定义=移除容器和挂载卷** | **改为 compose down + 命名卷删除**（-v 语义）；输出加粗警示「数据（providers/keys/插件/usage）不可恢复；重建=make up（声明式全量重播种）」+ 实施前自动快照提示（docker volume export 或明示跳过）——**拍板项：销毁语义确认** |
| certs | ✓ 在位（TLS 后置占位） | 无 | 不变 |

测试保证方案（实施轮验证矩阵）：八命令逐个实测全绿（config 幂等/env 0600+compose config/up 探活+播种+输出/check 含 API 断言/reload=全链重建后 check 复绿/logs 非空快照/down 后零残留+make up 复活）+ bats ①~⑦ 全量 + 幂等重跑。

## 四、历史代码/文档移除 + 目录规整方案

### 4.1 移除清单（逐项）
| # | 项 | 依据 |
|---|---|---|
| X1 | compose/.env.example | 本方案 §二 E1（单源纪律） |
| X2 | baseline.yml prune-list 旧单测（193-197） | §一 1.2 替换 |
| X3 | Makefile reload 热重注册形态 | §三 reload 语义改全链重建 |
| X4 | README/引用处 .env.example 残留指引 | §二 E3 |
| X5 | docker/magpie-gw/ 旧安装三件 | 已清理 ✓（PR #91）——复核无回潮 |

### 4.2 目录规整方案（实施后布局）
```
solutions/magpie-gw/
├── Makefile                     # 八命令薄层
├── README.md                    # 入口+部署+接入手册+测试（单文档）
├── magpie-gw.sample.yaml        # 配置唯一模板
├── magpie-gw.yaml               # 部署态（gitignore 0600）
├── .env                         # 渲染产物（gitignore 0600；make env 生成）
├── compose/
│   ├── docker-compose.yml       # 主编排
│   └── docker-compose.ports.yml # 动态 override（make up 生成；gitignore）
├── deploy/                      # 部署期脚本（自包含）
│   ├── yaml-vars                # yaml→env 渲染器
│   ├── seed-gateway-keys.py     # gateway_keys 播种
│   └── seed-provider.py         # backend provider 播种
├── tests/magpie-gw.bats         # 七用例
└── certs/                       # 运行时证书（gitignore；TLS 后置）
```
（seed-gateway-keys.py 从根迁入 deploy/——与 seed-provider 同区；Makefile 引用同步。docs/local/magpie-gw/COMPOSE-PLAN.md 状态段补「实施完成+本轮 OPS 记录」。）

## 五、实施轮验证方案
八命令逐个实测矩阵（见 §三末行）+ baseline static-lint 复跑绿 + bats 全量 + 幂等重跑 + down 后 up 复活全链（含播种）——全部原文进交付报告。
