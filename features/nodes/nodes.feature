# Requirement: （REQ 待需求方确认——阶段 C 计划书确认范围；依据 docs/global/05-镜像体系需求.md §3 镜像清单/§4 D12/D13/D15/D28、docs/global/nodes/*.md 权威清单与 config/image-registry.yaml layers 段）
Feature: 13 缓存层 Dockerfile 化（集中 docker/ 目录）
  每层 Dockerfile 存在于 docker/（Dockerfile.<节点名>）；
  FROM 引用符合分层语义（base=ubuntu digest 锁定；sources=ghcr base digest 锁定；
  其余层=登记制品 ai-infra/<上游>:stable——manifest digest 锁定随 CI 阶段 F 首推完成）；
  登记表 13 层登记齐全且 from 链依赖序正确；
  每层含版本自检冒烟命令结构。

  @contract(pr_layers_exist, 0)
  Scenario: 13 层 Dockerfile 齐备
    When 校验层文件

  @contract(pr_layers_exist, 0)
  Scenario: FROM 锁定形态符合分层语义
    When 校验层 FROM

  @contract(pr_layers_registry, 0)
  Scenario: 登记表 13 层登记齐全且依赖序正确
    When 校验层登记

  @contract(pr_layers_smoke, 0)
  Scenario: 每层含版本自检冒烟命令结构
    When 校验层冒烟结构
  Scenario: gateway 部署声明模板在位（B5-3；8000/9999 宿主映射可配+组件开关渲染位）
    When 校验 gateway 声明模板
