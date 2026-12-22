# Requirement: （volume-init 语义层无独立 REQ-CORE 条目；需求依据 = docs/global/03-核心库需求.md §4.1 分层、§6 缺陷 #4/#5 与 contracts/volume.yaml，待需求方确认）
Feature: 卷初始化（计划/执行分离）
  dry-run 与实际执行共用同一计划函数，行为记录与计划逐行一致（修缺陷 #4）；
  保留清单在目标卷根内展开、支持含空格路径（修缺陷 #5）；
  卷模式初始化消费原语层 dk_volume_check，无标签/归属不符被拒并报归属

  @contract(vi_apply, 0)
  Scenario: 同一输入下计划与行为记录逐行一致
    When 生成计划 只读
    And 执行初始化
    Then 退出码为 0
    And 计划与行为记录逐行一致
    And 记录含路径 my dir/my file.txt

  @contract(vi_apply, 0)
  Scenario: 保留条目实际保留未被覆盖
    When 执行初始化
    Then 退出码为 0
    And 卷文件内容为 user-old-app 于 app.conf
    And 卷文件内容为 user-space-conf 于 space dir/space file.conf
    And 卷文件内容为 seed-space 于 my dir/my file.txt

  @contract(vi_apply, 0)
  Scenario: 重复初始化幂等（第二次全 skip）
    When 执行初始化
    And 再次执行初始化
    Then 退出码为 0
    And 行为记录动作 skip 共 4 行
    And 行为记录动作 preserve 共 2 行
    And 行为记录动作 copy 共 0 行

  @contract(vi_plan, 0)
  Scenario: glob 保留清单含子目录模式正确展开
    When 生成计划 只读
    Then 退出码为 0
    And 计划动作 preserve 共 2 行
    And 计划含路径 space dir/space file.conf

  @contract(vi_preserve_resolve, 0)
  Scenario: 解析命中含空格路径
    When 解析保留清单
    Then 退出码为 0
    And 解析命中行 共 2 行
    And 解析命中含 app.conf
    And 解析命中含 space dir/space file.conf

  @contract(vi_plan, 1)
  Scenario: 源目录不存在时计划被拒
    When 生成计划 源缺失
    Then 退出码为 1
    And 语义码为 CORE-FS-001

  @contract(vi_apply, 1)
  Scenario: 源目录不存在时执行被拒
    When 执行初始化 源缺失
    Then 退出码为 1
    And 语义码为 CORE-FS-001

  @contract(vi_plan, 1.1)
  Scenario: 保留清单缺失时计划被拒
    When 生成计划 清单缺失
    Then 退出码为 1
    And 无语义码

  @contract(vi_apply, 1.3)
  Scenario: 保留清单缺失时执行被拒
    When 执行初始化 清单缺失
    Then 退出码为 1
    And 无语义码

  @contract(vi_preserve_resolve, 1)
  Scenario: 保留清单不存在时解析被拒
    When 解析保留清单 清单缺失
    Then 退出码为 1
    And 无语义码

  @contract(vi_apply, 1.1)
  Scenario: 无标签卷初始化被原语层拒绝
    Given 已有无标签的测试卷
    When 卷模式执行初始化 卷为 无标签卷
    Then 退出码为 1
    And 语义码为 DK-VOL-003
    And 归属已报出

  @contract(vi_apply, 1.2)
  Scenario: 归属不符卷初始化被原语层拒绝
    Given 已有方案标签不匹配的测试卷
    When 卷模式执行初始化 卷为 不匹配卷
    Then 退出码为 1
    And 语义码为 DK-VOL-001
    And 归属已报出为 other-solution

  @contract(vi_apply, 0)
  Scenario: 接管确认后初始化继续执行
    Given 已有无标签的测试卷
    When 卷模式执行初始化 卷为 无标签卷 带接管 已确认
    Then 退出码为 0
    And 接管事件已记录
