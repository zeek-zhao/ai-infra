# Requirement: REQ-CORE-013
Feature: 通用工具
  端口探测、磁盘余量、时间戳与版本比较：版本必须按数字逐段比较而非字符串比较

  @contract(util_probe_tcp, 0)
  Scenario: 监听中的端口探测可达
    Given 本机已有一个监听端口
    When 探测端口
    Then 退出码为 0
    And 输出键 reachable 值为 true

  @contract(util_probe_tcp, 1)
  Scenario: 无人监听时探测不可达
    When 探测端口 端口为 1
    Then 退出码为 1
    And 无语义码

  @contract(util_probe_tcp, 1.1)
  Scenario: 探测超时报 CORE-UTIL-002
    When 探测端口 地址为 黑洞地址 超时为 1
    Then 退出码为 1
    And 语义码为 CORE-UTIL-002

  @contract(util_disk_free, 0)
  Scenario: 磁盘可用空间为整数兆
    When 查询磁盘可用空间 路径为 tmp
    Then 退出码为 0
    And 输出键 free_mb 值为正整数

  @contract(time_now_iso, 0)
  Scenario: 当前时刻为带时区的时间戳
    When 查询当前时刻
    Then 退出码为 0
    And 输出为带时区的 ISO8601

  @contract(ver_compare, 0)
  Scenario: 较小版本比较结果为负
    When 比较版本 1.9 与 1.10
    Then 退出码为 0
    And 输出键 compare 值为 -1

  @contract(ver_compare, 0)
  Scenario: 较大版本比较结果为正
    When 比较版本 1.10 与 1.9
    Then 退出码为 0
    And 输出键 compare 值为 1

  @contract(ver_compare, 0)
  Scenario: 相等版本比较结果为零
    When 比较版本 2.0.0 与 2.0.0
    Then 退出码为 0
    And 输出键 compare 值为 0

  @contract(ver_compare, 0)
  Scenario: 前缀后缀不影响比较
    When 比较版本 v1.2.3-rc1 与 1.2.3
    Then 退出码为 0
    And 输出键 compare 值为 0

  @contract(ver_parse, 0)
  Scenario: 解析剥离前缀与后缀
    When 解析版本 v1.2.3-rc1
    Then 退出码为 0
    And 输出键 version 值为 1.2.3

  @contract(ver_parse, 1)
  Scenario: 非法版本被拒绝
    When 解析版本 abc
    Then 退出码为 1
    And 语义码为 CORE-VER-001

  @contract(ver_parse, 0)
  Scenario: JSON 输出为统一信封
    When 解析版本 v2.5.0 输出为 JSON
    Then 退出码为 0
    And 输出含键 json:code,json:data,json:errors,json:meta,json:ok,json:warnings
