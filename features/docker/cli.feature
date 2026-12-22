# Requirement: （docker 原语层无独立 REQ-CORE 条目；需求依据 = docs/global/03-核心库需求.md §4.1 原语层与 contracts/docker.yaml cli 族，待需求方确认）
Feature: docker 命令统一包装
  dk_cli 先验二进制、daemon 与版本再透传执行：三道前置检查对应三个既有语义码，
  版本实测以宿主 daemon（28.4.0）为真实对象，低于最低版本的路径以注入触达

  @contract(dk_cli, 0)
  Scenario: 包装执行 info 命令成功
    When 包装执行docker命令 info
    Then 退出码为 0

  @contract(dk_cli, 1)
  Scenario: docker 不存在被拒绝
    When 注入故障后包装执行docker命令 无可执行文件 info
    Then 退出码为 1
    And 语义码为 DK-CLI-001

  @contract(dk_cli, 1.1)
  Scenario: 未知子命令执行失败
    When 包装执行docker命令 bogus-subcommand
    Then 退出码为 1
    And 语义码为 DK-CLI-002

  @contract(dk_cli, 1.2)
  Scenario: daemon 不可达被拒绝
    When 注入故障后包装执行docker命令 daemon不可达 info
    Then 退出码为 1
    And 语义码为 DK-DMN-001

  @contract(dk_cli, 1.3)
  Scenario: 版本低于最低要求被拒绝
    When 注入故障后包装执行docker命令 低版本 info
    Then 退出码为 1
    And 语义码为 DK-DMN-002
