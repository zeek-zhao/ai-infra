# Requirement: （docs/global/05-镜像体系需求.md §8 v2.2.0 magpie-gw 自建镜像策略——官方基底
# digest 锁定 + Bun/插件烘焙 + 三 tag；docs/global/nodes/magpie-gw.md 权威重写；需求方
# 2026-12-27 批准全套。旧二进制安装形态退役：install.sh/entrypoint/seed 移除）
Feature: magpie-gw 自建镜像交付
  官方基底 digest 锁定（BUILD_BASE_REF）+ Bun + 7 插件烘焙（6 npm 社区件 +
  mu-zi-lee/magpie-our-free-model）；构建期冒烟断言（插件清单全量/Bun 版本）；
  登记表随交付公开（§7.5/§8.1，撤销 private 待 W9）。

  Scenario: 自建镜像可构建且 magpie 版本输出官方格式
    Given magpie 镜像已构建
    When 容器内运行 magpie 版本命令
    Then 退出码为 0
    And 输出版本为官方格式

  Scenario: 插件烘焙清单全量在位
    Given magpie 镜像已构建
    Then 插件清单含 6 个 npm 社区件
    And 插件清单含 OFM 插件

  Scenario: 登记表随交付公开（撤销 private 待 W9）
    Then 登记表公开清单含 magpie-gw
    And 登记表 private 待 W9 清单不含 magpie-gw
