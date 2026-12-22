# Requirement: REQ-CORE-011
Feature: 凭据读写
  凭据读写唯一入口：env 与 0600 文件双源、占位值与长度不足被拒、三种失败细分语义码、
  脱敏固定 ***、删除需确认（前作缺陷 REQ-CORE-009/010/012 一并修掉）。
  场景一律使用临时目录夹具与虚构值，不触碰真实凭据。

  @contract(token_get, 0)
  Scenario: 从环境变量读取凭据
    Given 环境变量中已有凭据
    When 从环境变量读取凭据
    Then 退出码为 0
    And 输出键 value 值为 tok-env-12345678

  @contract(token_get, 0)
  Scenario: 从 0600 文件读取凭据并剥离回车换行
    Given 凭据文件已写入带回车换行的值
    When 从文件读回凭据
    Then 退出码为 0
    And 输出键 value 值为 tok-file-12345678

  @contract(token_get, 0)
  Scenario: 自动来源优先环境变量
    Given 环境变量中已有凭据
    And 凭据文件已写入合法值
    When 自动读取凭据
    Then 退出码为 0
    And 输出键 value 值为 tok-env-12345678

  @contract(token_get, 0)
  Scenario: 请求 JSON 输出时返回统一信封
    Given 环境变量中已有凭据
    When 从环境变量读取凭据 输出为 JSON
    Then 退出码为 0
    And 输出含键 json:code,json:data,json:errors,json:meta,json:ok,json:warnings

  @contract(token_get, 0)
  Scenario: 读取凭据时值不写入日志
    Given 环境变量中已有凭据
    When 从环境变量读取凭据
    Then 退出码为 0
    And 日志不含明文 tok-env-12345678

  @contract(token_get, 1)
  Scenario: 双源均落空时报凭据为空
    Given 环境变量中无凭据
    When 读取缺失的凭据
    Then 退出码为 1
    And 语义码为 CORE-AUTH-001

  @contract(token_set, 0)
  Scenario: 经标准输入写入凭据文件并收敛权限
    When 写入凭据到文件 文件为 cred.txt 值为 tok-new-12345678
    Then 退出码为 0
    And 文件权限为 0600 路径为 cred.txt

  @contract(token_set, 0)
  Scenario: 写入内容与输入一致
    When 写入凭据到文件 文件为 cred2.txt 值为 tok-abc-98765
    Then 退出码为 0
    And 文件内容为 tok-abc-98765 路径为 cred2.txt

  @contract(token_set, 0)
  Scenario: 写入后经文件源读回一致
    When 写入凭据到文件 文件为 cred-roundtrip.txt 值为 tok-round-123456
    Then 退出码为 0
    When 从文件读回凭据 文件为 cred-roundtrip.txt
    Then 退出码为 0
    And 输出键 value 值为 tok-round-123456

  @contract(token_set, 1)
  Scenario: 占位值被拒绝
    When 写入凭据到文件 文件为 cred3.txt 值为 CHANGE_ME_TOKEN
    Then 退出码为 1
    And 语义码为 CORE-AUTH-002

  @contract(token_set, 1)
  Scenario: 尖括号占位被拒绝
    When 写入凭据到文件 文件为 cred4.txt 值为 <your-token-here>
    Then 退出码为 1
    And 语义码为 CORE-AUTH-002

  @contract(token_set, 1.1)
  Scenario: 凭据长度不足被拒绝
    When 写入凭据到文件 文件为 cred5.txt 值为 abc
    Then 退出码为 1
    And 语义码为 CORE-AUTH-003

  @contract(token_set, 1.2)
  Scenario: 注入权限故障后写入失败
    When 注入权限故障后写入凭据到文件 文件为 cred6.txt 值为 tok-ok-12345678
    Then 退出码为 1
    And 语义码为 CORE-FS-002

  @contract(token_validate, 0)
  Scenario: 合法凭据通过校验
    When 校验凭据值 值为 tok-valid-12345
    Then 退出码为 0

  @contract(token_validate, 0)
  Scenario: 自定义最短长度生效
    When 校验凭据值 值为 abc 最短为 3
    Then 退出码为 0

  @contract(token_validate, 1)
  Scenario: 空凭据被拒绝
    When 校验凭据值 值为空
    Then 退出码为 1
    And 语义码为 CORE-AUTH-001

  @contract(token_validate, 1.1)
  Scenario: 占位凭据被拒绝
    When 校验凭据值 值为 CHANGE_ME_SECRET
    Then 退出码为 1
    And 语义码为 CORE-AUTH-002

  @contract(token_validate, 1.2)
  Scenario: 长度不足被拒绝
    When 校验凭据值 值为 short
    Then 退出码为 1
    And 语义码为 CORE-AUTH-003

  @contract(token_mask, 0)
  Scenario: 脱敏固定输出三星
    When 脱敏凭据值 值为 super-secret-9999
    Then 退出码为 0
    And 输出键 masked 值为 ***

  @contract(token_mask, 0)
  Scenario: 脱敏不保留长度信息
    When 脱敏凭据值 值为 ab
    Then 退出码为 0
    And 输出键 masked 值为 ***

  @contract(token_delete, 0)
  Scenario: 确认后删除凭据文件
    Given 凭据文件已写入合法值
    When 删除凭据文件 已确认
    Then 退出码为 0
    And 文件不存在 路径为 token.file

  @contract(token_delete, 0)
  Scenario: 文件本不存在时幂等成功
    When 删除凭据文件 已确认 文件为 no-such.key
    Then 退出码为 0

  @contract(token_delete, 64)
  Scenario: 非交互未确认被拒绝
    Given 凭据文件已写入合法值
    When 删除凭据文件
    Then 退出码为 64
    And 语义码为 CONF-001
