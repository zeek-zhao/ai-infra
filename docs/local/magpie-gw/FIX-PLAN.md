# magpie-gw：四问题排查方案 + README 八命令改写 + 功能保证（方案 v0.1）

> 形态：草稿（零代码改动方案轮——取证只读已完成；需求方确定后实施）
> 参照：需求方四问题（2026-12-30）；现状基线=main（compose 薄层+声明式播种+down 销毁语义）
> 取证实况（2026-12-30 17:2x）：容器 magpie-gw **不存在**；yaml ports={'3425':3425,'3430':3430} ✓；
> .env PORTS=3425 3430 ✓；compose/docker-compose.ports.yml 在位且内容正确（16:32 需求方 up 生成）；
> 双 -f compose config 全正确（command web/ports 双发布/MAGPIE_WEB_KEY 注入）；
> ai-infra-net ✓；**卷已删**（需求方 down 销毁语义实证）；CI stable 三 tag 在位（stable/stable-20261230/stable-magpie-v0.1.7760）

## 一、问题①「对外映射端口未生效」——取证与结论

### 1.1 机制取证（三重证据全正确）
| 证据 | 实况 |
|---|---|
| override 生成 | ports.yml 在位（需求方 up 时生成）：command=web + ports 3425:3425/3430:3430 |
| 双 -f 合成 | compose config 渲染：published 3425/3430 + command web + MAGPIE_WEB_KEY 注入 |
| 渲染链 | yaml ports → yaml-vars PORTS → .env → ports.yml 全链一致 |
| 环境依赖 | ai-infra-net ✓；ghcr 登录 ✓；CI stable 镜像三 tag ✓ |

### 1.2 根因判定
机制无缺陷；**实态=容器缺席**（docker port 报 No such container）。结合「卷已删」：需求方执行了 make down（销毁语义按定义删容器+卷），**down 后未再 make up**——「端口未生效」=对 down 态的观测（无容器即无发布）。次级可能：需求方 up 在播种步失败后看到旧容器缺席（up 内 compose up 先行，播种失败容器仍在——可排除）。
### 1.3 实施轮修复（非缺陷修复=观测与引导强化）
| # | 改动 |
|---|---|
| F1 | make up 末行输出增「发布实态」行：`已发布: 3425→3425 3430→3430`（PORTS 空时输出 `零暴露（3425/3430 经 gateway 反代；启用=ports 取消注释）`）——观测口径一目了然 |
| F2 | make check 增「端口发布实态」断言节：PORTS 非空时校验 docker port 与声明逐条一致（缺失=FAIL 带修复指引）；PORTS 空时校验 docker port 为空 |
| F3 | make down 输出末行增「当前处于 down 态——网页/API 停服；恢复=make up」 |
| F4 | README「网页三步」补第 4 步：`make check` 确认端口发布实态（含 PORTS 未声明提示语） |
| F5 | bats ⑤ 保持自适应断言（已覆盖两态）+ 增 F2 同款一致性校验 |

## 二、问题②「--ensure-key0 奇怪文件」——取证与结论

### 2.1 取证
全仓（work-magpie + $HOME 顶层）未发现名为 `--ensure-key0` 的文件（本地未复现）。代码面排查：ensure-key0 仅作为 seed-gateway-keys.py 的模式 flag 经 argv 传递，全链无以 flag 值为名的输出重定向/写文件路径。
### 2.2 判定与修复
最可能=需求方操作目录中手误（如 `> --ensure-key0` 重定向碎片）或历史 Makefile 版本（impl-2 前）残留。实施轮防御性修复：
| # | 改动 |
|---|---|
| F6 | seed-gateway-keys.py --ensure-key0 分支参数白名单化：非 yaml 路径（`--`/`-` 前缀）直接 fail 并提示用法（杜绝任何 flag 值被当路径消费） |
| F7 | 请求需求方提供该文件所在路径+创建时间，回溯定位后按根因补修（未提供则按 F6 防御收口） |

## 三、问题③ README 按八命令标准流改写（零手工散步骤）

### 3.1 改写原则
- 骨架=八命令（config/env/up/check/reload/logs/down/certs 占位）各一节：干什么/前置/典型输出
- 手动项全部收纳：backend_api 填写=config 文件内（已收纳）；ports 启用=yaml 取消注释（已收纳）；gateway_keys=yaml 声明或自动生成（已收纳）；down 数据语义=需求方销毁定义（醒目注记）
- 散步骤清除清单：docker exec gateway-key add（→ gateway_keys 声明替代，已收纳）；手动 docker login ghcr（→ 首次 make up 提示一条命令；实施轮 F8：make up 预检 ghcr 登录态并给出一键登录命令）
### 3.2 README 章节形态（改写稿要点）
1. 快速开始（config→env→up→check 四步，含典型输出）
2. 八命令参考表（含 reload=全链重建/down=销毁语义醒目注记）
3. 接入手册（网页 ?k/API Bearer/插件管理/gateway key 声明）
4. 端口与暴露（PORTS 形态全表+发布实态说明=F1/F2 联动）
5. 测试（bats 七用例）
（实施轮全文重写落 solutions/magpie-gw/README.md）

## 四、问题④ 八命令功能保证（实施轮验证矩阵）

逐命令「执行+对应功能验证」矩阵（全绿标准）：
| 命令 | 执行 | 功能验证（PASS 标准） |
|---|---|---|
| config | make config | 幂等不覆盖+提示 |
| env | make env | .env 0600+compose config ✓ |
| up | make up（PORTS 1:1 声明态） | Up healthy+**docker port 双发布实态**+播种验证+地址/curl 输出 |
| check | make check | 全节 ✓（含 F2 端口发布实态断言+API 断言） |
| reload | make reload | 重建+check 复绿 |
| logs | make logs | 非空快照 |
| down | make down | 容器/卷零残留+销毁警示（F3 提示） |
| certs | make certs | 证书生成占位 |
| up 复活 | make up | 声明式全量重播种（provider/gateway_keys/插件继承 7 件） |
+ bats ①~⑦ 全量 + baseline static-lint（含 §一 F1 修复后的 prune-tags 断言）复跑绿
