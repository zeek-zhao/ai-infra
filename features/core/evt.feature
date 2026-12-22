# Requirement: REQ-CORE-003
Feature: 事件与日志
  事件统一经 evt 产出：stdout 只出数据，日志落 stderr，凭据类字段自动打码

  @contract(evt_emit, 0)
  Scenario: 正常产出一条 INFO 事件
    When 产出一条事件 级别为 INFO 消息为 服务启动完成
    Then 退出码为 0
    And 事件日志写在 stderr
    And stdout 为空

  @contract(evt_emit, 0)
  Scenario: 事件可携带语义码
    When 产出一条事件 级别为 ERROR 消息为 端口被占用 语义码为 CORE-UTIL-002
    Then 退出码为 0
    And 事件语义码为 CORE-UTIL-002

  @contract(evt_emit, 0)
  Scenario: 凭据类字段自动打码
    When 产出一条事件 级别为 INFO 消息为 携带凭据 字段为 token=abcdef123456
    Then 退出码为 0
    And 日志字段已打码 键为 token
    And 日志不含明文 abcdef123456

  @contract(evt_emit, 0)
  Scenario: 请求 JSON 输出时返回统一信封
    When 产出一条事件 级别为 INFO 消息为 信封检查 输出为 JSON
    Then 退出码为 0
    And 输出含键 json:code,json:data,json:errors,json:meta,json:ok,json:warnings

  @contract(evt_emit, 1)
  Scenario: 缺少消息被拒绝
    When 产出一条事件 级别为 INFO 消息为空
    Then 退出码为 1
    And 语义码为 CORE-EVT-001

  @contract(evt_emit, 1)
  Scenario: 缺少来源被拒绝
    When 产出一条事件 级别为 INFO 来源为空 消息为 探测
    Then 退出码为 1
    And 语义码为 CORE-EVT-001

  @contract(evt_emit, 1.1)
  Scenario: 非法级别被拒绝
    When 产出一条事件 级别为 TRACE 消息为 探测
    Then 退出码为 1
    And 语义码为 CORE-EVT-002

  @contract(evt_set_trace, 0)
  Scenario: 设置追踪标识后事件自动携带
    When 设置追踪标识为 op-123
    And 产出一条事件 级别为 INFO 消息为 第一步
    Then 退出码为 0
    And 日志含追踪标识 op-123

  @contract(evt_set_trace, 0)
  Scenario: 缺省自动生成追踪标识
    When 设置追踪标识为 自动
    Then 退出码为 0
    And 输出含键 trace

  @contract(evt_capture_begin, 0)
  Scenario: 开始捕获一段事件
    When 开始捕获检查项 PF-01
    Then 退出码为 0

  @contract(evt_capture_end, 0)
  Scenario: 结束捕获返回行号区间
    When 开始捕获检查项 PF-01
    And 产出一条事件 级别为 INFO 消息为 区间内日志
    And 结束捕获检查项 PF-01
    Then 退出码为 0
    And 输出含键 from,to
    And 区间至少含一条事件

  @contract(evt_capture_end, 1)
  Scenario: 未开始的捕获无法结束
    When 结束捕获检查项 PF-XX
    Then 退出码为 1
    And 语义码为 CORE-EVT-001

  @contract(log_info, 0)
  Scenario: info 壳产出 INFO 级事件
    When 以 info 壳记录 消息为 服务就绪
    Then 退出码为 0
    And 事件级别为 INFO

  @contract(log_info, 1)
  Scenario: info 壳空消息被拒绝
    When 以 info 壳记录 消息为空
    Then 退出码为 1
    And 语义码为 CORE-EVT-001

  @contract(log_warn, 0)
  Scenario: warn 壳产出 WARN 级事件
    When 以 warn 壳记录 消息为 磁盘水位偏高
    Then 退出码为 0
    And 事件级别为 WARN

  @contract(log_error, 0)
  Scenario: error 壳产出 ERROR 级事件
    When 以 error 壳记录 消息为 上游连接失败
    Then 退出码为 0
    And 事件级别为 ERROR

  @contract(log_debug, 0)
  Scenario: debug 壳产出 DEBUG 级事件
    When 以 debug 壳记录 消息为 调试细节
    Then 退出码为 0
    And 事件级别为 DEBUG
