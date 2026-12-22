# Requirement: （REQ 待需求方确认——阶段 D 计划书确认范围；依据 docs/global/05-镜像体系需求.md §3 交付镜像 7/§5-2 验收、docs/global/nodes/{devbox-ssh,devbox-ssh-plus,devbox-dsh,gateway,mcp-gw,magpie-gw,deploy-kit}.md 与 config/image-registry.yaml artifacts 段）
Feature: 7 交付镜像重构（docker/ 集中目录）
  七份 Dockerfile 在位（docker/Dockerfile.<名>）；FROM 引用符合登记制品语义
  （ghcr base@sha256 digest 锁定或 ai-infra/<制品>:stable——manifest digest 锁定随
  CI 阶段 F 首推）；登记表 7 artifacts 齐全且 def 路径指向 docker/；
  每份含版本自检冒烟命令结构。

  @contract(dl_files_exist, 0)
  Scenario: 七份 Dockerfile 齐备
    When 校验交付镜像文件

  @contract(dl_files_exist, 0)
  Scenario: FROM 引用符合登记制品语义
    When 校验交付镜像 FROM

  @contract(dl_registry, 0)
  Scenario: 登记表 7 artifacts 齐全且 def 路径指向 docker/
    When 校验交付登记

  @contract(dl_smoke, 0)
  Scenario: 每份含版本自检冒烟命令结构
    When 校验交付冒烟结构
