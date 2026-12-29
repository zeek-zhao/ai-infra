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

## 2026-12-27 站点凭证 services 节接线（需求方拍板）

- sample 增 services 节（11 键：github 1 + jenkins 3 + gerrit 3 + atlassian 4）——逐项注释
  语义/必填性/降级行为；占位安全形式（example.com/<USERNAME>/<TOKEN>），凭证零入库红线
- 官方键名逐站实证：github=v2.4.2 消费 GITHUB_PERSONAL_ACCESS_TOKEN（dummy→401 实测；
  拍板点名 GITHUB_MCP_TOKEN 非官方键——双键同值注入兼容）；jenkins 三键=镜像启动校验
  输出实证；atlassian 四键=0.24.11 wheel 源码在册；gerrit 1.0.8 官方消费面=JSON 配置
  文件（GERRIT_CONFIG_PATH/GERRIT_BASE_URL）——entrypoint 由 GERRIT_URL 生成
  /home/mcp/gerrit-config.json 并导出官方键（该版本无用户名/密码消费字段，预留传导）
- 链路：services.* →（MAPPING OPTIONAL 扩展+胶水 github 双键）→ answers(0600) →
  deploy -e → 容器 env → 各站进程消费
- 验收：bats ⑨ 接线核验（env 键在场）；github 真实检索数据断言需 GITHUB_MCP_TOKEN
  （无 token=设备流引导——v2.4.2 实证，「公共只读检索」口径待需求方复核）

## 2026-12-27（晚）收官四项（需求方拍板：分支清理/TLS 烘焙/日志脱敏/sample 调整+输出收敛+TESTING）

- gerrit TLS 链镜像烘焙：docker/mcp-gw/gerrit-chain.pem（叶子+AIA 官方源 Sectigo R36
  中间，叶子 2027-04-20 到期）COPY 入镜像 CA 库+update-ca-certificates——重建不丢，
  替代运行时注入
- deploy.py 拉起参数日志脱敏：-e 凭证（TOKEN/PASSWORD/SECRET 模式）值打码 ***
- sample：ORG 实值化；data_dir 键移除（不做容器内数据保留特殊处理）；ports 默认注释态
  1:1 预写（取消注释生效，默认零暴露）
- 输出收敛+精简：DEPLOY_ROOT 缺省=solutions/mcp-gw/output/（report/certs/state/render/
  config/日志统一落此，不入库）；make up 终端只留结果/入口/测试指引（全文日志
  output/deploy.log）；完成后提示逐站测试指引
- TESTING.md 新增：配置→部署→测试→凭证管理全流程手册（含逐站可复制冒烟命令+生效保证）

## 2026-12-28 四站 sse 接入修复（需求方实测反馈：仅 8888 聚合 github——三站未接 sse）

- supervisor 四程序编排：supergateway ×4 实例（stdio→sse 转发）——8888 github/8890
  gerrit/8891 atlassian/8892 jenkins，每站一个 sse 端点（端口形态选型：supergateway
  单 --stdio 限制下多端口直观稳定，需求方确认；mcp-gw-supervisor.conf 镜像烘焙）
- entrypoint 缺省=四站编排启动（supervisord -n，归一身份运行；显式传参=单进程 gosu
  直跑兼容）；Dockerfile +supervisor 安装+conf COPY+CMD 移除
- 聚合范围更新：8888=github 48/8890=gerrit 7/8891=atlassian 96/8892=jenkins 12
  （round-8 前形态仅 8888 聚合 github——本轮修复取代）
- bats 新增 ⑭-⑰ 四站 sse 用例（sse-call.sh 两阶段调用器随附——亦为用户侧工具）；
  ports 注释态预写四端口（取消注释后 DSH/Magpie 逐站 URL 直连）
- USAGE §① 端点表/§② 四端点接入 JSON/TESTING §4 sse-call 逐站命令同步

## 2026-12-28 完全自包含精简（需求方拍板：跨方案依赖移除/官方键名扁平/直连 docker run）

- DEPLOY_CLI（gateway deploy_suite_run）跨方案依赖移除——up/check 改直连 docker run
  （沿 devbox-ssh 最新实现：零暴露默认/ports 注释态 1:1（直连编排已支持）/env 注入/
  ai-infra.service.* labels/PROBE 就绪探针 90s 轮询）
- deploy/declaration.tpl 与 answers.env 删除（选型：labels/probe/env 并入 Makefile
  变量区——直连形态无需声明模板）；certs 目标删除（mcp-gw 无 TLS 消费——certgen
  跨方案引用消除，M1 例外注记）
- sample 改官方 env 键名扁平形态（10 键：GITHUB_PERSONAL_ACCESS_TOKEN/JENKINS_URL/
  JENKINS_USER/JENKINS_API_TOKEN/GERRIT_URL/GERRIT_AUTH_TOKEN/GERRIT_USERNAME/
  CONFLUENCE_URL/CONFLUENCE_PERSONAL_TOKEN/JIRA_URL/JIRA_PERSONAL_TOKEN——直读零翻译）
- yaml 解析=方案内 deploy/yaml-vars.sh（sh+awk 扁平解析，eval 安全单引号输出；
  gw-yaml-to-vars.py 跨方案引用删除）
- 范围外相对路径引用终态=0（完全自包含断言——方案目录内零跨目录路径引用）
- 双键兼容注入：github（PERSONAL_ACCESS_TOKEN+MCP_TOKEN）/jenkins（USER+USERNAME）/
  gerrit（AUTH_TOKEN+HTTP_PASSWORD——镜像内 entrypoint 双名兼容，重建部署即用）
- 直连形态零部署态文件落盘（凭证 -e 注入零入库红线更强）；gateway 遗留键注入胶水/
  output 收敛目录随 deploy_suite_run 移除一并退役

## 2026-12-28 单端口 HTTPS v3（需求方确认：caddy 443 TLS+services 矩阵路径路由）

- 架构 v3：services 矩阵渲染 → supervisord（caddy + supergateway 实例×N 内网端口
  自动分配，实例失败自动重启）+ caddy 443 TLS 终止（certgen 自签挂载）+ handle_path
  路径路由（/<station>/<user>/* → 实例，flush_interval -1 SSE 不缓冲）
- supervisor conf 由 services 矩阵渲染生成（render-stack.sh 配置驱动——静态 conf
  缺失根除：第一轮 CI 根因=main squash 丢失 conf 文件而 Dockerfile COPY 引用必败，
  v3 渲染形态根除该类根因）；静态 conf 文件与 COPY 删除
- sample v3：ports 注释态 ["8888": 443] 预写（宿主 8888=容器 443 TLS 入口，验收手动
  打开）；services 列表形态（每站多用户多凭证——官方 env 键名直读零翻译，user 字段=
  接入 URL <user> 段）
- Makefile certs 目标回归（方案内 deploy/tls-certgen.sh 自签 mcp-gw 域名 CN 825 天）
- bats：HTTPS 路径路由逐站用例（sse-call.sh v3 URL 形态）+ 多用户多实例并存断言
- USAGE/TESTING 同步 v3 形态（https://<IP>:8888/<station>/<user>/sse+certgen 自签
  信任说明）

## 2026-12-29 round-22：移除 HTTPS/HTTP-only（需求方拍板）
- 移除：tls-certgen.sh/caddy :443 TLS 站点/双配置文件（mcp-config-http.json 退役）/
  证书 SAN 断言；HTTP-only=唯一形态（caddy :80/ports 缺省 ["8889": 80]/单配置
  mcp-config.json=http://<LAN-IP>:8889 形态纯 JSON）
- 保留：gerrit-chain.pem 出站 TLS 信任链（gerrit 服务器 CA——非服务端 HTTPS，
  entrypoint CA 注入/挂载/Makefile chain 复制不变）
- 二遍残留审核：tls-certgen/:443/mcp-gw.crt/.key/subjectAltName/CA 信任/自签/8888/
  https 自引用 全清零；白名单保留=gerrit-chain/update-ca-certificates/sse-call -k
  （兼容）/外站业务 URL
