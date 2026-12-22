# Requirement: （目标可达性语义层无独立 REQ-CORE 条目；需求依据 = contracts/errors.yaml CORE-NET-001 与 contracts/core.yaml net 族声明，待需求方确认）
Feature: 目标可达性
  net_check 在端口探测之上给语义判定：不可达即 CORE-NET-001 带码失败

  @contract(net_check, 0)
  Scenario: 监听端口判定可达
    Given 本机已有一个监听端口
    When 检查目标可达性
    Then 退出码为 0
    And 输出键 reachable 值为 true

  @contract(net_check, 1)
  Scenario: 无人监听判定不可达
    When 检查目标可达性 端口为 1
    Then 退出码为 1
    And 语义码为 CORE-NET-001
