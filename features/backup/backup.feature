# Requirement: （backup 模块无独立 REQ-CORE 条目；需求依据 = docs/global/03-核心库需求.md §4.2 backup 行、冻结契约 contracts/restore.yaml 布局/保留/仓定义与 contracts/backup.yaml，待需求方确认）
Feature: 快照与恢复回环
  快照布局 <方案ID>/<主机短名>/<YYYYMMDD-HHMMSS>/ + sha256sums.txt，滚动保留 3 份
  （restore.yaml retention）；坏快照 sha256 校验拒绝落位（DEPLOY-BAK-001 exit 3）；
  恢复 cp -a 保 0600 与凭据原值（restore.yaml L4「随机凭据原值不重随机」）

  @contract(bak_create, 0)
  Scenario: 快照创建含 sha256 与权限清单及原相对结构
    When 创建快照
    Then 退出码为 0
    And 快照含文件 sha256sums.txt
    And 快照含文件 modes.txt
    And 快照含文件 app.conf
    And 快照含文件 conf/main.yaml

  @contract(bak_create, 0)
  Scenario: 滚动保留 3 份自动删最旧
    When 带时间戳创建快照 时间为 20260101-010001
    And 带时间戳创建快照 时间为 20260101-010002
    And 带时间戳创建快照 时间为 20260101-010003
    And 带时间戳创建快照 时间为 20260101-010004
    Then 退出码为 0
    And 快照库份数为 3
    And 快照库不含 20260101-010001

  @contract(bak_latest, 0)
  Scenario: 最新快照指向最后一次
    When 带时间戳创建快照 时间为 20260201-010001
    And 带时间戳创建快照 时间为 20260201-010002
    And 查最新快照
    Then 退出码为 0
    And 最新快照含 20260201-010002

  @contract(bak_latest, 1)
  Scenario: 无快照时报错
    When 查最新快照
    Then 退出码为 1
    And 无语义码

  @contract(bak_restore, 0)
  Scenario: 恢复回环（清空目标后 diff -r 全等且 0600 保留）
    When 创建快照
    And 清空落位目录
    And 恢复快照
    Then 退出码为 0
    And 目标与快照全等
    And 目标文件权限为 600 于 app.conf

  @contract(bak_restore, 3)
  Scenario: 坏快照拒绝落位
    When 创建快照
    And 篡改快照内文件
    And 恢复快照
    Then 退出码为 3
    And 语义码为 DEPLOY-BAK-001

  @contract(bak_create, 1)
  Scenario: 方案目录缺失被拒
    When 创建快照 方案为 no-such-sol
    Then 退出码为 1
    And 语义码为 CORE-FS-001
