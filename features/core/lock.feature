# Requirement: REQ-CORE-013
Feature: 操作锁
  同名操作互斥：同一操作名并发时后者以 CORE-LOCK-001（exit 6）冲突退出，释放幂等
  （REQ-CORE-013 缺陷表第 6 条：lock 定义了退出码 6 但没有实现）

  @contract(lock_acquire, 0)
  Scenario: 空闲时获取锁成功
    When 获取锁 名为 deploy
    Then 退出码为 0

  @contract(lock_acquire, 6)
  Scenario: 锁被占用时冲突退出
    Given 已持有同名锁
    When 获取锁 名为 deploy
    Then 退出码为 6
    And 语义码为 CORE-LOCK-001

  @contract(lock_release, 0)
  Scenario: 释放已持有的锁
    Given 已持有同名锁
    When 释放锁 名为 deploy
    Then 退出码为 0

  @contract(lock_release, 0)
  Scenario: 释放未持有的锁幂等成功
    When 释放锁 名为 deploy
    Then 退出码为 0
