# Requirement: （deploy 部署套件无独立 REQ-CORE 条目；需求依据 = docs/global/03-核心库需求.md §4.2 deploy 行、§8 步骤 10、errors.yaml DEPLOY-* 与 contracts/deploy.yaml，待需求方确认）
Feature: 部署套件编排
  六步编排：配置定位 → preflight（--skip-preflight 可跳）→ 渲染（幂等复验）→
  拉起 → 自检（失败停容器 + pre-restore 快照回滚）→ 报告三份落部署根；
  配置显式提供但不可读 → CFG-001 exit 2；verify 失败 → VER-001 exit 4；
  SIGINT → USR-001 exit 130

  @contract(deploy_suite_run, 2)
  Scenario: 显式配置不可读全落空
    When 执行部署 配置为 no-such.env 部署根为 deploy-root
    Then 退出码为 2
    And 语义码为 DEPLOY-CFG-001

  @contract(deploy_suite_run, 1)
  Scenario: preflight 阻断（声明 host_port 被占用）
    Given devbox 镜像已构建
    And 部署答案文件已就绪
    And 端口已被占用 端口为 8888
    When 执行部署 部署根为 deploy-root
    Then 退出码为 1
    And 语义码为 DEPLOY-PF-001

  @contract(deploy_suite_run, 0)
  Scenario: preflight 阻断时 skip-preflight 强制继续
    Given devbox 镜像已构建
    And 部署答案文件已就绪
    And 端口已被占用 端口为 8888
    When 执行部署 部署根为 deploy-root 配置为 answers.env 跳过预检
    Then 退出码为 0
    And 容器在跑 容器名 devbox-ssh-e2e

  @contract(deploy_suite_run, 0)
  Scenario: 非交互部署成功（answers 文件非交互提供）
    Given devbox 镜像已构建
    And 部署答案文件已就绪
    When 执行部署 部署根为 deploy-root 配置为 answers.env
    Then 退出码为 0
    And 容器在跑 容器名 devbox-ssh-e2e
    And 探针响应 端口为 2222
    And 报告三份落部署根

  @contract(deploy_suite_run, 0)
  Scenario: 重复部署幂等
    Given 部署答案文件已就绪
    When 执行部署 部署根为 deploy-root 配置为 answers.env
    And 再次执行部署 部署根为 deploy-root 配置为 answers.env
    Then 退出码为 0
    And 容器在跑 容器名 devbox-ssh-e2e

    @contract(deploy_suite_run, 0)
  Scenario: 异端口映射（ports.yaml host_port 驱动 8888→22）
    Given devbox 镜像已构建
    And 部署答案文件已就绪
    When 执行部署 部署根为 deploy-root 配置为 answers.env 跳过预检
    Then 退出码为 0
    And 拉起参数含异端口映射 8888:22

@contract(deploy_suite_run, 4)
  Scenario: 自检失败停容器并回滚
    Given devbox 镜像已构建
    And 部署答案文件已就绪 探针为 永假
    When 执行部署 部署根为 deploy-root 配置为 answers.env 跳过预检
    Then 退出码为 4
    And 语义码为 DEPLOY-VER-001
    And 容器不存在 容器名 devbox-ssh-e2e
    And 回滚快照存在

  Scenario: G+D 组合部署（验收矩阵：gateway 双端口断言+devbox 8888→22 并存）
    Given devbox 镜像已构建
    When 组合部署 gateway 与 devbox
    Then 退出码为 0
    And 组合断言 gateway 双端口 devbox 单端口并存

  Scenario: PF-001 声明 host_port 驱动（批 2 收敛：容器 port 占用不再误报）
    Given devbox 镜像已构建
    And 部署答案文件已就绪
    And 端口已被占用 端口为 2222
    When 执行部署 部署根为 deploy-root 配置为 answers.env
    Then 退出码为 0
    And 拉起参数含异端口映射 8888

  Scenario: PF-001 真占用仍阻断（声明 host_port=8888 被占用）
    Given devbox 镜像已构建
    And 部署答案文件已就绪
    And 端口已被占用 端口为 8888
    When 执行部署 部署根为 deploy-root 配置为 answers.env
    Then 退出码为 1
    And 语义码为 DEPLOY-PF-001
