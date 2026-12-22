# Requirement: （config 端口真源无独立 REQ-CORE 条目；需求依据 = docs/global/03-核心库需求.md §4.2、§6 缺陷 #1/#2/#3 与 contracts/config.yaml，待需求方确认）
Feature: 端口唯一真源
  ports.yaml schema 机器可读校验（字段完备性，修缺陷 #2「备注不可读」）；
  冲突矩阵报出同号双源（复现缺陷 #1 的 8082 形态）与 loopback/published 撞车；
  exit 0/1 供 CI 门禁

  @contract(cfg_ports_load, 0)
  Scenario: 合法真源通过并输出统计
    When 加载端口真源
    Then 退出码为 0
    And 输出键 schema_version 值为 2
    And 输出键 entries 值为 12
    And 输出键 published 值为 3

  @contract(cfg_ports_load, 1)
  Scenario: 缺 schema_version 被拒绝
    When 加载端口文件 文件为 no-sv.yaml
    Then 退出码为 1
    And 语义码为 CFG-001

  @contract(cfg_ports_load, 1)
  Scenario: 条目缺 published 字段被拒绝
    When 加载端口文件 文件为 no-published.yaml
    Then 退出码为 1
    And 语义码为 CFG-001

  @contract(cfg_ports_load, 1)
  Scenario: 端口非整数被拒绝
    When 加载端口文件 文件为 bad-type.yaml
    Then 退出码为 1
    And 语义码为 CFG-001

  @contract(cfg_ports_conflicts, 0)
  Scenario: 合法真源无冲突且统计正确
    When 冲突矩阵真源
    Then 退出码为 0
    And 输出键 entries 值为 12
    And 输出键 published 值为 3
    And 输出键 conflicts 值为 0

  @contract(cfg_ports_conflicts, 1)
  Scenario: 同号双服务进矩阵（复现缺陷 #1 的 8082 双源形态）
    When 冲突矩阵文件 文件为 dup-8082.yaml
    Then 退出码为 1
    And 矩阵含冲突 类型为 duplicate_port 端口为 8082

  @contract(cfg_ports_conflicts, 1)
  Scenario: loopback 与 published 同真进矩阵
    When 冲突矩阵文件 文件为 loopback-pub.yaml
    Then 退出码为 1
    And 矩阵含冲突 类型为 loopback_published 端口为 3430

  @contract(cfg_ports_conflicts, 1)
  Scenario: 缺字段清单进矩阵
    When 冲突矩阵文件 文件为 no-published.yaml
    Then 退出码为 1
    And 矩阵含冲突 类型为 schema 端口为 -

  @contract(cfg_ports_conflicts, 0)
  Scenario: 未发布端口不进发布统计
    When 冲突矩阵文件 文件为 partial-published.yaml
    Then 退出码为 0
    And 输出键 entries 值为 3
    And 输出键 published 值为 2
