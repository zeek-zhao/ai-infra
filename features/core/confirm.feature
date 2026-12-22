# Requirement: REQ-BASE-018
Feature: 确认闸门
  破坏性动作统一确认：非交互且未显式确认必须以 CONF-001（exit 64）拒绝，不得挂住；
  显式确认后放行。需求依据 = 01-项目背景 REQ-BASE-018 逃生门语义与
  docs/global/03-核心库需求.md §4.1 / §8 步骤 4（确认闸门无独立 REQ-CORE 条目）。

  @contract(confirm_or_exit, 64)
  Scenario: 非交互未确认被拒绝
    When 请求确认
    Then 退出码为 64
    And 语义码为 CONF-001

  @contract(confirm_or_exit, 0)
  Scenario: 显式确认后通过
    When 请求确认 已带确认参数
    Then 退出码为 0

  @contract(confirm_or_exit, 0)
  Scenario: 请求 JSON 输出时返回统一信封
    When 请求确认 已带确认参数 输出为 JSON
    Then 退出码为 0
    And 输出含键 json:code,json:data,json:errors,json:meta,json:ok,json:warnings
