# Requirement: REQ-CORE-008
Feature: 文件系统
  原子写、权限收敛与属主归一：写入内容经 stdin 传入，不进命令行参数

  @contract(fs_write_atomic, 0)
  Scenario: 原子写入并收敛权限
    When 原子写入文件 路径为 a.txt 内容为 hello-123 权限为 0600
    Then 退出码为 0
    And 文件权限为 0600 路径为 a.txt

  @contract(fs_write_atomic, 0)
  Scenario: 内容经标准输入传递
    When 原子写入文件 路径为 b.txt 内容为 stdin-line-2
    Then 退出码为 0
    And 文件内容为 stdin-line-2 路径为 b.txt

  @contract(fs_write_atomic, 1)
  Scenario: 目录不可写时失败
    Given 以 nobody 身份执行
    When 原子写入文件 路径为 locked/x.txt 内容为 x
    Then 退出码为 1
    And 语义码为 CORE-FS-001

  @contract(fs_write_atomic, 1.1)
  Scenario: 权限收敛失败时报 CORE-FS-002
    When 注入权限故障后原子写入 路径为 c.txt 内容为 x
    Then 退出码为 1
    And 语义码为 CORE-FS-002

  @contract(fs_write_atomic, 1.2)
  Scenario: 属主变更失败时报 CORE-FS-003
    Given 以 nobody 身份执行
    When 原子写入文件 路径为 d.txt 内容为 x 属主为 root:root
    Then 退出码为 1
    And 语义码为 CORE-FS-003

  @contract(fs_write_atomic, 1.3)
  Scenario: 跨文件系统改名失败时报 CORE-FS-004
    When 注入跨盘故障后原子写入 路径为 e.txt 内容为 x
    Then 退出码为 1
    And 语义码为 CORE-FS-004

  @contract(fs_ensure_dir, 0)
  Scenario: 创建目录并收敛权限
    When 幂等创建目录 路径为 sub1 权限为 0750
    Then 退出码为 0
    And 目录权限为 0750 路径为 sub1

  @contract(fs_ensure_dir, 0)
  Scenario: 目录已存在时幂等成功
    When 幂等创建目录 路径为 sub2 权限为 0755
    And 幂等创建目录 路径为 sub2 权限为 0755
    Then 退出码为 0

  @contract(fs_ensure_dir, 1)
  Scenario: 父目录不可写时失败
    Given 以 nobody 身份执行
    When 幂等创建目录 路径为 locked/sub3 权限为 0755
    Then 退出码为 1
    And 语义码为 CORE-FS-001

  @contract(fs_ensure_dir, 1.1)
  Scenario: 已存在目录权限收敛失败
    Given 以 nobody 身份执行
    When 幂等创建目录 路径为 exist555 权限为 0755
    Then 退出码为 1
    And 语义码为 CORE-FS-002

  @contract(fs_chown_recursive, 0)
  Scenario: 递归归属归一
    When 递归变更属主 路径为 tree 属主为 root:root
    Then 退出码为 0
    And 文件属主为 root:root 路径为 tree/f1

  @contract(fs_chown_recursive, 1)
  Scenario: 无特权时属主变更失败
    Given 以 nobody 身份执行
    When 递归变更属主 路径为 tree2 属主为 root:root
    Then 退出码为 1
    And 语义码为 CORE-FS-003

  @contract(fs_check_secure, 0)
  Scenario: 合规的凭据文件通过校验
    When 校验凭据文件 路径为 sec1.txt 属主期望为当前用户
    Then 退出码为 0

  @contract(fs_check_secure, 1)
  Scenario: 权限过宽的凭据文件不合规
    When 校验凭据文件 路径为 sec2.txt 属主期望为当前用户
    Then 退出码为 1
    And 语义码为 CORE-AUTH-004

  @contract(fs_check_secure, 1)
  Scenario: 属主不符的凭据文件不合规
    When 校验凭据文件 路径为 sec3.txt 属主期望为 root
    Then 退出码为 1
    And 语义码为 CORE-AUTH-004

  @contract(fs_temp_cleanup, 0)
  Scenario: 清理指定前缀的残留临时文件
    When 清理前缀为 tmpdemo 的临时文件 目录为 clen
    Then 退出码为 0
    And 输出键 removed 值为 2

  @contract(fs_temp_cleanup, 0)
  Scenario: 目录不存在时幂等成功
    When 清理前缀为 tmpdemo 的临时文件 目录为 nothere
    Then 退出码为 0
