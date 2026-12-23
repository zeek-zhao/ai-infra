# Requirement: （分层构建引擎无独立 REQ-CORE 条目；需求依据 = docs/global/03-核心库需求.md §4.1 策略层、errors.yaml DK-BLD-001/002/003、image-registry.yaml cache_rule 与 contracts/build.yaml，待需求方确认）
Feature: 分层构建引擎
  FROM digest 强制闸门、缓存独立引用闸门（DK-BLD-002）、构建缓存逐层 HIT/MISS
  可观测（日志行 + 汇总）、先测后推（DK-BLD-003，红不入库）、tag 纪律

  @contract(bld_build, 1)
  Scenario: 构建上下文缺 Dockerfile 被拒绝
    When 构建制品 制品为 base Dockerfile 为 missing.dockerfile
    Then 退出码为 1
    And 语义码为 DK-BLD-001

  @contract(bld_build, 1.3)
  Scenario: FROM 未锁定 digest 被闸门拒绝
    When 构建制品 制品为 base Dockerfile 为 Dockerfile.unpinned
    Then 退出码为 1
    And 语义码为 DK-BLD-004

  @contract(bld_build, 1.1)
  Scenario: 缓存引用命中业务 tag 被拒绝
    When 构建制品 制品为 base Dockerfile 为 docker/Dockerfile.base 缓存引用为 base
    Then 退出码为 1
    And 语义码为 DK-BLD-002

  @contract(bld_build, 1.2)
  Scenario: 构建失败经 dk_cli 透传
    When 构建制品 制品为 base Dockerfile 为 Dockerfile.badcmd 缓存类型为 local 缓存目录为 buildcache-fail
    Then 退出码为 1
    And 语义码为 DK-CLI-002

  @contract(bld_build, 0)
  Scenario: base 首次构建缓存未命中可观测
    When 构建制品 制品为 base 上下文为仓库根 Dockerfile 为 docker/Dockerfile.base 缓存类型为 local 缓存目录为 buildcache 标签为 ai-infra/base:dev
    Then 退出码为 0
    And 输出含键 hit,miss
    And 缓存事件已记录

  @contract(bld_build, 0)
  Scenario: base 二次构建缓存 HIT 可观测
    When 构建制品 制品为 base 上下文为仓库根 Dockerfile 为 docker/Dockerfile.base 缓存类型为 local 缓存目录为 buildcache 标签为 ai-infra/base:dev
    Then 退出码为 0
    And 输出键 hit 值为正整数
    And 缓存事件已记录

  @contract(bld_smoke, 0)
  Scenario: 冒烟通过写校验凭证
    When 构建制品 制品为 base 上下文为仓库根 Dockerfile 为 docker/Dockerfile.base 缓存类型为 local 缓存目录为 buildcache 标签为 ai-infra/base:dev
    And 冒烟制品 制品为 base 镜像为 ai-infra/base:dev
    Then 退出码为 0
    And 输出键 smoke_cred 值非空
    And 冒烟凭证文件存在

  @contract(bld_smoke, 1)
  Scenario: 非基底镜像冒烟不过
    When 冒烟制品 制品为 raw 镜像为 ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd
    Then 退出码为 1
    And 语义码为 DK-CLI-002

  @contract(bld_push, 1)
  Scenario: 未冒烟推送被拒绝（红不入库）
    When 推送制品 制品为 base 镜像为 ghcr.io/zeek-zhao/base:stable 标签为 stable
    Then 退出码为 1
    And 语义码为 DK-BLD-003

  @contract(bld_push, 1.1)
  Scenario: tag 纪律违规被拒绝
    When 构建制品 制品为 base 上下文为仓库根 Dockerfile 为 docker/Dockerfile.base 缓存类型为 local 缓存目录为 buildcache-tag 标签为 ghcr.io/zeek-zhao/base:latest
    And 冒烟制品 制品为 base 镜像为 ghcr.io/zeek-zhao/base:latest
    And 推送制品 制品为 base 镜像为 ghcr.io/zeek-zhao/base:latest 标签为 latest
    Then 退出码为 1
    And 无语义码

  Scenario: 非 CI 环境本地推送被硬闸拒绝（D23 红线——需求方立线改向）
    Given 已登录 ghcr
    When 构建制品 制品为 base 上下文为仓库根 Dockerfile 为 docker/Dockerfile.base 标签为 ghcr.io/zeek-zhao/base:stable
    And 冒烟制品 制品为 base 镜像为 ghcr.io/zeek-zhao/base:stable
    And 推送制品 制品为 base 镜像为 ghcr.io/zeek-zhao/base:stable 标签为 stable
    Then 退出码为 1
    And 语义码为 DK-BLD-003

  @contract(bld_push, 0)
  Scenario: registry 拉取验证（G 阶段 ghcr ai-infra/base:stable 在位实证）
    Given 已登录 ghcr
    When 拉取验证 镜像为 ghcr.io/zeek-zhao/ai-infra/base:stable
    Then 退出码为 0
    And 拉取成功
