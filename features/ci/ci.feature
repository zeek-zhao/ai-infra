# Requirement: （REQ 待需求方确认——阶段 F 计划书确认范围；依据 docs/global/05-镜像体系需求.md D3/D4/D23、AGENTS 硬约束 9/14 与 config/image-registry.yaml push_policy/retain）
Feature: CI 构建流水线与 prune（不重编/CI-only 推送）
  build.yml 分层 job 链（needs 依赖序）+ 输入变更检测 skip + digest 传递 +
  CI-only 推送（PR 语境只测不推）；prune.yml retain-3 + prune-list.py 纯函数离线单测；
  mirror-sync 不受影响。

  @contract(ci_build_workflow, 0)
  Scenario: build.yml 关键段在位
    When 校验 build workflow

  @contract(ci_build_workflow, 0)
  Scenario: Dockerfile ARG 化（BUILD_BASE_REF 模板）
    When 校验层 ARG 化

  @contract(ci_job_graph, 0)
  Scenario: job 依赖序与登记表 from 链一致（python 模拟断言——act 不可用替代）
    When 校验 job 依赖序

  @contract(ci_prune, 0)
  Scenario: prune.yml 关键段在位
    When 校验 prune workflow

  @contract(prune_list, 0)
  Scenario: prune-list 离线单测（10 tag → 删 7 留 3）
    When 计算删除清单 10 个
    And 删除清单计数为 7
    And 保留清单计数为 3

