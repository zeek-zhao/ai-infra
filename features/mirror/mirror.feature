# Requirement: （REQ 待需求方确认——阶段 E 计划书确认范围；依据 docs/global/05-镜像体系需求.md D1/D10/W2/W8、§3 mirror 18 与 docs/global/nodes/mirror.*.md）
Feature: mirror ×18 入库与 nightly 同步流水线
  18 份 stub（docker/Dockerfile.mirror.<名>）在位且 FROM=登记 source、LABEL 三字段、
  无 RUN/COPY；workflow 含 cron/inputs 单件过滤/GITHUB_TOKEN 登录/幂等规则/回写步骤；
  image-registry mirrors 18 件对齐（homepage 撤销注记）。

  @contract(mirror_stub_exist, 0)
  Scenario: 18 份 stub 在位且结构合规
    When 校验 mirror stub

  @contract(mirror_workflow, 0)
  Scenario: workflow 关键段在位
    When 校验 mirror workflow

  @contract(mirror_registry, 0)
  Scenario: 登记表 mirrors 18 件对齐
    When 校验 mirror 登记
