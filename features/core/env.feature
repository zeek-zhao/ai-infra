# Requirement: （部署根校验无独立 REQ-CORE 条目；需求依据 = contracts/errors.yaml CORE-ENV-001 与 contracts/core.yaml env 族声明，待需求方确认）
Feature: 部署根校验
  部署根必须已设置且实测可写：未设置、路径不存在或只读都以 CORE-ENV-001 拒绝

  @contract(env_require, 0)
  Scenario: 参数指定部署根且可写
    Given 部署根目录已就绪
    When 校验部署根 路径为 deploy-root
    Then 退出码为 0
    And 输出含键 deploy_root

  @contract(env_require, 0)
  Scenario: 环境变量提供部署根
    Given 部署根目录已就绪
    And 环境变量已设置部署根
    When 校验部署根
    Then 退出码为 0

  @contract(env_require, 1)
  Scenario: 部署根未设置被拒绝
    Given 环境变量中无部署根
    When 校验部署根
    Then 退出码为 1
    And 语义码为 CORE-ENV-001

  @contract(env_require, 1)
  Scenario: 部署根只读被拒绝
    Given 以 nobody 身份执行
    And 部署根目录只读
    When 校验部署根 路径为 readonly-root
    Then 退出码为 1
    And 语义码为 CORE-ENV-001
