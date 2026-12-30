# CHANGES —— devbox-ssh 变更史（实现轮摘要；详见 git log 与 PR）

## 2026-12-30 compose 形态+文档+清理（本轮）

- compose 化：compose/{docker-compose.yml,.env.example,.gitignore}（沿 devbox-dsh
  PR #140 多映射 override 实测形态）；`make env` 同源渲染 .env（0600 不入库）；
  Makefile up/down/logs=compose 薄层（reload/check/test 不变）
- 数据目录 runtime/ 全 bind 归拢（work 同路径+/work+home）；named volume 退役
  （compose 形态拒绝，迁移命令见 sample/README）
- 冗余清理：sample user_password "123"→空（P0 对齐 devbox-dsh #123，密码登录默认
  不启用）；头注释单一出处化
- 文档：README 全量扩写（部署/访问/Plus/挂载形态/排障）+TESTING 新建+CHANGES 新建
- bats：⑪ 空密码自动 skip；⑲ compose 链 smoke 新增

## 2026-12-28 结构重组（v4 运行态挂载形态，沿 devbox-dsh；PR #111）

- docker/devbox-ssh → solutions/devbox-ssh/services/（每服务一文件：主配 include+
  sshd/ttyd/filebrowser+entrypoint）；Dockerfile 瘦身（环境本体烘焙，conf/entrypoint
  零烘焙 RUN 断言）；Makefile 挂载纪律；README 首建
- bats ⑱ 运行态挂载断言；supervisorctl 通道切主配

## 2026-12-27 端口裁剪+横幅修正（PR #75/#76/#78 系）

- EXPOSE 收敛 22 7681 8081（3000/8082 移除——拍板+盘点）；config/ 登记同步（需求 PR）
- [devbox] 横幅迁移宿主侧 make up（IP/用户/工作区/映射实际状态）；entrypoint 精简

## 2026-12-27 五点反馈（PR #74 系）

- 容器 IP 提示；work 权限归一+~/work 入口；FB 多目录 symlink 农场；默认工作区 /work；
  3000/8082 盘点呈报

## 2026-12-26 首轮交付+验收反馈（PR #61/#64 系）

- UID/GID auto+dev_user 参数化归一；Makefile 七目标；端口默认零暴露；bats 功能实证
- ttyd --writable 根因修复；密码登录；FB 挂载根配置化；组网件开关移除

## 2026-12-30 端口互斥裁决落位（本轮）

- 默认=内部端口零暴露（sample/.env.example/README 三处口径统一：映射示例改自选空闲
  宿主端口；2222/7681/8081 与 devbox-dsh 在跑部署互斥注记落 sample/.env.example/README）
- README 访问节重写：默认零暴露（容器名直连/gateway 反代）+调试暴露=用户手动开映射
  三步指南（自选端口→make up→make check 冲突自查）
- 验证：默认 docker port 零发布断言+容器名直连三服务实测（SSH/ttyd/FB）；手动开映射
  形态宿主访问实测（ssh -p 12222/curl 17681/18081）+bats 回归
