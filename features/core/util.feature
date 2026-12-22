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

  @contract(util_rand, 0)
  Scenario: 缺省长度与字符集
    When 生成随机串
    Then 退出码为 0
    And 输出键 value 长度为 16 且仅含字母数字

  @contract(util_rand, 0)
  Scenario: 指定长度与十六进制字符集
    When 生成随机串 长度为 12 字符集为 十六进制
    Then 退出码为 0
    And 输出键 value 长度为 12 且仅含十六进制字符

  @contract(util_rand, 1)
  Scenario: 随机源不可用时报 CORE-UTIL-001
    When 注入随机源故障后生成随机串
    Then 退出码为 1
    And 语义码为 CORE-UTIL-001

  @contract(util_sanitize, 0)
  Scenario: 缺省模式净化主机短名
    When 净化字符串 值为 My_Host.01
    Then 退出码为 0
    And 输出键 value 值为 yost01

  @contract(util_sanitize, 0)
  Scenario: 自定义模式保留指定字符
    When 净化字符串 值为 My_Host.01 模式为 a-zA-Z0-9._
    Then 退出码为 0
    And 输出键 value 值为 My_Host.01

  @contract(util_sanitize, 0)
  Scenario: 全部字符越界时输出为空
    When 净化字符串 值为 !!!
    Then 退出码为 0
    And 输出键 value 值为空

  @contract(util_retry, 0)
  Scenario: 首次成功不再重试
    Given 一个立即成功的任务
    When 重试任务 上限为 3
    Then 退出码为 0
    And 输出键 attempts 值为 1

  @contract(util_retry, 0)
  Scenario: 第二次尝试成功
    Given 一个第二次尝试才成功的任务
    When 重试任务 上限为 3
    Then 退出码为 0
    And 输出键 attempts 值为 2
    And 共尝试了 2 次

  @contract(util_retry, 1)
  Scenario: 重试耗尽后失败且无语义码
    Given 一个注定失败的任务
    When 重试任务 上限为 3
    Then 退出码为 1
    And 无语义码
    And 共尝试了 3 次

  @contract(time_to_epoch, 0)
  Scenario: UTC 时刻转换为时间戳
    When 转换时间为时间戳 2026-01-01T00:00:00Z
    Then 退出码为 0
    And 输出键 epoch 值为 1767225600

  @contract(time_to_epoch, 0)
  Scenario: 带时区偏移的时刻转换为时间戳
    When 转换时间为时间戳 2026-06-01T12:00:00+08:00
    Then 退出码为 0
    And 输出键 epoch 值为 1780286400

  @contract(time_to_epoch, 0)
  Scenario: 缺省时区按 UTC 处理
    When 转换时间为时间戳 2026-06-01T12:00:00
    Then 退出码为 0
    And 输出键 epoch 值为 1780315200

  @contract(time_to_epoch, 1)
  Scenario: 非法时间格式被拒绝
    When 转换时间为时间戳 not-a-time
    Then 退出码为 1
    And 语义码为 CORE-TIME-001

  @contract(time_humanize, 0)
  Scenario: 不足一分钟的秒数换算
    When 换算可读时长 65
    Then 退出码为 0
    And 输出键 human 值为 1分钟5秒

  @contract(time_humanize, 0)
  Scenario: 跨小时的秒数换算
    When 换算可读时长 3661
    Then 退出码为 0
    And 输出键 human 值为 1小时1分钟1秒

  @contract(time_humanize, 0)
  Scenario: 跨天的秒数换算
    When 换算可读时长 90061
    Then 退出码为 0
    And 输出键 human 值为 1天1小时1分钟1秒

  @contract(time_humanize, 0)
  Scenario: 零秒换算为零
    When 换算可读时长 0
    Then 退出码为 0
    And 输出键 human 值为 0秒

  @contract(time_humanize, 0)
  Scenario: 整天换算不产生零单位
    When 换算可读时长 172800
    Then 退出码为 0
    And 输出键 human 值为 2天
