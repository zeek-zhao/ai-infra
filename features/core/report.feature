# Requirement: REQ-CORE-006
Feature: 报告
  报告由事件流汇总生成：YAML 为唯一源，FAIL 无修复建议被机器强制拒绝，verdict 由 summary 计算

  @contract(rpt_init, 0)
  Scenario: 初始化一份 preflight 报告
    When 初始化报告 类型为 preflight 方案为 devbox-ssh 主机为 zk-01
    Then 退出码为 0
    And 输出含键 kind,solution,host

  @contract(rpt_init, 1)
  Scenario: 非法报告类型被拒绝
    When 初始化报告 类型为 weekly 方案为 devbox-ssh 主机为 zk-01
    Then 退出码为 1
    And 语义码为 CORE-REP-002

  @contract(rpt_init, 1)
  Scenario: 缺少目标信息被拒绝
    When 初始化报告 类型为 preflight 缺少目标
    Then 退出码为 1
    And 语义码为 CORE-REP-002

  @contract(rpt_item, 0)
  Scenario: 追加一条 PASS 检查项
    Given 报告已初始化
    When 追加检查项 PF-01 名称 守护进程可达 结果 PASS
    Then 退出码为 0

  @contract(rpt_item, 0)
  Scenario: FAIL 项带修复建议被接受
    Given 报告已初始化
    When 追加检查项 PF-02 名称 磁盘余量 结果 FAIL 修复为 清理日志目录
    Then 退出码为 0

  @contract(rpt_item, 1)
  Scenario: FAIL 无修复建议被硬拒绝
    Given 报告已初始化
    When 追加检查项 PF-03 名称 端口被占用 结果 FAIL 修复缺失
    Then 退出码为 1
    And 语义码为 CORE-REP-001

  @contract(rpt_finish, 0)
  Scenario: 全部通过时判定为 PASSED
    Given 报告含两条通过项
    When 收尾计算判定
    Then 退出码为 0
    And 输出键 verdict 值为 PASSED

  @contract(rpt_finish, 0)
  Scenario: 存在失败项时判定为 FAILED
    Given 报告含通过项与失败项
    When 收尾计算判定
    Then 退出码为 0
    And 输出键 verdict 值为 FAILED

  @contract(rpt_finish, 0)
  Scenario: 仅剩跳过项时判定为 SKIPPED
    Given 报告含一条跳过项
    When 收尾计算判定
    Then 退出码为 0
    And 输出键 verdict 值为 SKIPPED

  @contract(rpt_finish, 1)
  Scenario: 没有任何条目时收尾失败
    Given 报告已初始化
    When 收尾计算判定
    Then 退出码为 1
    And 语义码为 CORE-REP-003

  @contract(rpt_write, 0)
  Scenario: 落盘三份一致报告
    Given 报告含两条通过项
    When 写出报告到目录
    Then 退出码为 0
    And 输出含键 json_path,md_path,yaml_path
    And 三份报告文件已生成

  @contract(rpt_write, 1)
  Scenario: 输出目录不可写时报错
    Given 报告含两条通过项
    Given 输出目录由 root 建为只读
    Given 以 nobody 身份执行
    When 写出报告到只读目录
    Then 退出码为 1
    And 语义码为 CORE-FS-001

  @contract(rpt_render_md, 0)
  Scenario: 重新渲染既有报告
    Given 目录里已有报告文件
    When 重新渲染报告为 Markdown
    Then 退出码为 0
    And stdout 非空

  @contract(rpt_render_md, 1)
  Scenario: 未知 schema 版本被拒绝
    Given 目录里有未知版本的报告文件
    When 重新渲染报告为 Markdown
    Then 退出码为 1
    And 语义码为 CORE-REP-002
