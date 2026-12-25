# Requirement: （docs/global/05-镜像体系需求.md §7.5 可见性按消费角色 / §7.6 B2 关闭——官方 Linux 二进制 + SHA256SUMS 校验；docs/global/nodes/magpie-gw.md 端口 3425/3430；D18 /data 卷升级换镜像不换卷。实现批 5：B4 错包移除 + 官方二进制交付 + 卷集成）
Feature: magpie-gw 官方二进制交付
  B4 关闭：移除 PyPI 同名无关错包；安装落位 yetone/magpie 官方 release 二进制
  （SHA256SUMS 校验防源头替换）；/data 卷 volume-init 首启播种（升级=换镜像不换卷）；
  登记表声明 private 待 W9（投产前不转公开）。

  Scenario: 官方二进制在容器内可执行并输出版本
    Given magpie 镜像已构建
    When 容器内运行 magpie 版本命令
    Then 退出码为 0
    And 输出版本与登记一致

  Scenario: data 卷在位且运行用户可写（首启播种实证）
    Given magpie 镜像已构建
    Then 镜像声明 data 卷
    And 容器内 data 目录在位可写且已播种

  Scenario: 官方安装器正夹具安装成功落位可执行
    When 以正夹具运行安装器
    Then 退出码为 0
    And 已落位 magpie 可执行

  Scenario: SHA256 校验失败拒绝（篡改夹具）
    When 以篡改夹具运行安装器
    Then 退出码非 0
    And 输出含校验失败标记

  Scenario: 登记表声明 magpie-gw private 待 W9
    Then 登记表 private 待 W9 清单含 magpie-gw
    And 登记表公开清单不含 magpie-gw
