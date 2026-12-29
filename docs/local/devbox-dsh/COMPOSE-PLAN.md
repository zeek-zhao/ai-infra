# devbox-dsh：compose 形态方案 + 目录结构调整 + 项目优化清单（草稿 v0.1）

> 形态：草稿（需求方确认后实施——本文档=方案设计，主基线未动）
> 产出物：`compose/docker-compose.yml` + `compose/.env.example`（样本草稿）+ 本文档
> 日期：2026-12-29

## 一、compose 样本设计

### 1.1 参数盘点（全 env 化清单）
| 类别 | 参数 | 来源 |
|---|---|---|
| identity | COMPOSE_PROJECT_NAME/CONTAINER/NETWORK/RESTART_POLICY | yaml container_name/network + 拍板默认 |
| image | IMAGE（tag/digest 形态） | yaml image |
| 用户 | DEV_USER/PUID/PGID/TZ/USER_PASSWORD/SSH_PUBKEY | yaml dev_user/puid/pgid/tz/user_password+certs 产物 |
| 暴露 | PORTS（映射字符串）/FB_ROOT/FB_EXTRA | yaml ports/filebrowser_root |
| DSH | DSH_WEB_PORT/DSH_PROFILE/DSH_HOME/DSH_TRUSTED_HOSTS | yaml dsh.* |
| 目录 | WORK_DIR/HOME_DIR/DSH_HOME_HOST（纯本地化 runtime/ 布局） | yaml volumes.work/home/dsh_home |
| 版本口径 | DSH_VERSION（可省——镜像 ARG 为准） | yaml dsh.version |

### 1.2 选型记录
- **配置唯一源**：`devbox-dsh.yaml`（人工编辑唯一事实源）→ `make env` 经 yaml-vars **同源渲染生成 .env**（compose --env-file 消费）——零双源漂移；.env=渲染产物 gitignore
- **.env.example**：变量清单+缺省值+注释模板（供不用 yaml 的轻量用户直接手填）
- **两种形态并存**：`make up`（yaml 链，既有）与 `docker compose --env-file .env up -d`（compose 链，新增）——等价语义，用户二选一；Makefile 薄层包装后 UX 统一

### 1.3 Makefile 瘦身映射（compose 链实施时的目标改造）
| 目标 | compose 包装 |
|---|---|
| up | `docker compose --env-file .env up -d`（mkdir/chown 前置步骤保留或下沉 entrypoint 容器内 chown） |
| down | `docker compose down`（数据=bind 目录不删 ✓） |
| logs | `docker compose logs -f devbox-dsh` |
| reload | `docker compose restart devbox-dsh` |
| check/plugins/test | 不变（docker exec 形态 ✓ 与编排器无关） |

### 1.4 兼容性（三链等价实现方案）
- **trusted_hosts 渲染链**：yaml-vars 同源渲染 .env（LAN IP 宿主侧推导 ✓ 含 gateway_authority 补 :443）→ env 注入 → dsh.conf 展开——与 make up 完全同源 ✓
- **entrypoint 挂载链**：compose volumes 覆盖 services 目录/主配/entrypoint/dsh-plugins/sample 全部挂载 ✓（相对路径自 compose 文件目录解析 ✓）
- **权限一致检测**：compose 形态去 Makefile host-side chown 预步骤 → 依赖 entrypoint 容器内 chown（root 容器内 lchown bind ✓ 等价）；check 目标不变（运行态核验 ✓）

## 二、目录结构调整方案

### 2.1 现状
```
solutions/devbox-dsh/
├── dsh-home/     # ~/.dsh bind（166M 级——插件/清单/会话）
├── dev-home/     # /home/dev bind（用户环境）
├── .run/         # 运行产物（certs 等）
└── （work bind=方案目录本身——work/ 子目录随使用产生）
```
问题：生成目录与方案文件混布顶层；gitignore 逐条维护。

### 2.2 选型：`runtime/` 子目录归拢（推荐）
```
solutions/devbox-dsh/
├── runtime/            # 全部生成数据（gitignore 一条 /runtime/）
│   ├── dev-home/       # /home/dev bind
│   ├── dsh-home/       # ~/.dsh bind（需求方自管 git 仓根=此目录）
│   ├── work/           # /work bind
│   └── .run/           # certs 等运行产物
├── compose/            # docker-compose.yml + .env.example（样本）
├── services/ dsh-plugins/ deploy/ tests/ Makefile ...
```
- gitignore 收敛为 `/runtime/` + `.env` 两条 ✓
- 备份友好：需求方自管 git 仓根=`runtime/dsh-home/` ✓（路径变更=一次迁移：mv + yaml volumes 键改 runtime/ 前缀）
- 备选：维持顶层平铺+规整命名（迁移成本 0；语义清晰度略低）——**默认推荐 runtime/ 归拢，拍板后实施**

### 2.3 .gitignore 目标形态
```
/.env
/runtime/
```

## 三、项目审视→优化清单（需求方确认后实施；本轮只出清单）

### P0（正确性/安全）
1. `.gitignore` 补 `.env`（compose 链落地时——部署态凭据不入库）【随 compose 实施】
2. USAGE §0「token 易变」与 §4 插件会话双形态语义并存已如实——建议增加「未装插件+trusted_hosts 免端口形态组合不可用」的显式反例注记【文档】
3. dsh-plugins `available` 的 sample 解析失败兜底输出含内置清单——与「单源化」目标矛盾的残留（已注明非单源 ✓ 保留或收紧为报错——拍板）【脚本】

### P1（一致性/简化）
4. Makefile down/check 的 HOME_VOL 相对路径解析重复（两处 case 归一）→ 抽公共变量/一次归一【Makefile】
5. yaml-vars DSH_TRUSTED_HOSTS 手配透传注释与 sample 注释双份维护 → sample 为准、脚本注释精简【yaml-vars】
6. Makefile 横幅「首次访问/插件装载提示」两行较长 → 精简为单行+USAGE 引用【Makefile】
7. bats ⑯d era 门（skip 分支）在 slim 镜像成为死分支 → CI slim 镜像稳定后移除 era 门【tests】
8. ⑫/⑭/⑮ 的「镜像内 entrypoint 特性」skip 预检在 v4 运行态挂载下恒真 → 预检改运行态断言（或移除 skip 直接断言）【tests】

### P2（文档/体验）
9. USAGE 增「compose 形态」章节（与 make 链并列——随 compose 实施）【文档】
10. dsh-plugins 无参 usage 输出与 README/USAGE 文案同步（每次改脚本双处）→ 以脚本 usage 为唯一源【脚本/文档】
11. sample dsh.plugins 25+1 清单逐项用途注释（「用途后补」欠账）——需求方拍板后逐项补【sample】

## 四、实施顺序建议（确认后）
1. compose 样本+.env 渲染链（make env 目标）+Makefile 薄层改造 → 双链等价验证
2. 目录结构迁移（runtime/ 归拢+迁移指引）
3. 优化清单 P0→P1→P2 逐项（每项独立提交回归）
