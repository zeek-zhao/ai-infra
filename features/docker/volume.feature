# Requirement: （清理闸门与卷接管保护无独立 REQ-CORE 条目；需求依据 = docs/global/03-核心库需求.md §4.1 清理闸门/卷接管保护与 contracts/docker.yaml rm/volume 族，待需求方确认）
Feature: 清理闸门与卷接管保护
  无过滤删除的能力不存在；命中清单先打印；超阈值须显式 --yes 走 CONF-001；
  卷两级标签缺失或不匹配拒绝（DK-VOL-001）并报归属，逃生门 --take-over+--yes 经 CONF-001 且全程留事件

  @contract(dk_rm, 1)
  Scenario: 无过滤清理被闸门拒绝
    When 无过滤清理容器
    Then 退出码为 1
    And 语义码为 DK-RM-001

  @contract(dk_rm, 0)
  Scenario: 按标签清理命中容器并打印命中清单
    Given 已有三个带标签的测试容器
    When 按标签清理容器
    Then 退出码为 0
    And 输出键 removed 值为 3
    And 命中清单已打印

  @contract(dk_rm, 64)
  Scenario: 命中超阈值未确认被拒绝
    Given 已有十一个带标签的测试容器
    When 按标签清理容器
    Then 退出码为 64
    And 语义码为 CONF-001
    And 命中清单已打印

  @contract(dk_rm, 0)
  Scenario: 命中超阈值确认后删除
    Given 已有十一个带标签的测试容器
    When 按标签清理容器 已确认
    Then 退出码为 0
    And 输出键 removed 值为 11

  @contract(dk_rm, 0)
  Scenario: 无命中时幂等成功
    When 按标签清理容器
    Then 退出码为 0
    And 输出键 removed 值为 0

  @contract(dk_volume_check, 0)
  Scenario: 标签齐备的卷直接通过
    Given 已有标签齐备的测试卷
    When 校验卷接管资格 卷为 齐备卷 期望方案为 devbox-ssh
    Then 退出码为 0
    And 输出键 exists 值为 true
    And 输出键 managed 值为 true
    And 输出键 solution 值为 devbox-ssh

  @contract(dk_volume_check, 1)
  Scenario: 无标签卷被拒绝并报归属
    Given 已有无标签的测试卷
    When 校验卷接管资格 卷为 无标签卷 期望方案为 devbox-ssh
    Then 退出码为 1
    And 语义码为 DK-VOL-003
    And 归属已报出

  @contract(dk_volume_check, 1.1)
  Scenario: 方案标签不匹配被拒绝
    Given 已有方案标签不匹配的测试卷
    When 校验卷接管资格 卷为 不匹配卷 期望方案为 devbox-ssh
    Then 退出码为 1
    And 语义码为 DK-VOL-001
    And 归属已报出为 other-solution

  @contract(dk_volume_check, 64)
  Scenario: 接管未确认被拒绝
    Given 已有无标签的测试卷
    When 校验卷接管资格 卷为 无标签卷 期望方案为 devbox-ssh 带接管
    Then 退出码为 64
    And 语义码为 CONF-001

  @contract(dk_volume_check, 0)
  Scenario: 接管确认后放行并留事件
    Given 已有无标签的测试卷
    When 校验卷接管资格 卷为 无标签卷 期望方案为 devbox-ssh 带接管 已确认
    Then 退出码为 0
    And 输出键 taken_over 值为 true
    And 接管事件已记录

  @contract(dk_volume_check, 0)
  Scenario: 卷本不存在按通过处理
    When 校验卷接管资格 卷为 不存在的卷 期望方案为 devbox-ssh
    Then 退出码为 0
    And 输出键 exists 值为 false
