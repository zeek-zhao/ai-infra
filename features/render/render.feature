# Requirement: （render 模块无独立 REQ-CORE 条目；需求依据 = docs/global/03-核心库需求.md §4.2 render 行、G-a 拍板「Caddy 入口片段模板联动」与 contracts/render.yaml，待需求方确认）
Feature: 模板渲染
  {{VAR}} 渲染幂等（同输入 byte 级一致）；变量缺失硬失败不落盘（RND-001）；
  Caddyfile 入口片段模板 + 变量集联动渲染是核心用例

  @contract(rnd_render, 0)
  Scenario: 重复渲染 byte 级幂等
    When 渲染模板 输出为 out1.caddy
    And 再次渲染 输出为 out2.caddy
    Then 退出码为 0
    And 两次渲染 byte 一致

  @contract(rnd_render, 0)
  Scenario: Caddyfile 入口片段样例渲染正确
    When 渲染模板 输出为 caddy-sample.caddy
    Then 退出码为 0
    And 渲染输出含 reverse_proxy 127.0.0.1:3000
    And 渲染输出含 home.example.test
    And 渲染输出不含未替换占位

  @contract(rnd_render, 1)
  Scenario: 变量缺失硬失败且不落盘
    When 渲染模板 变量为 missing.env 输出为 never.out
    Then 退出码为 1
    And 语义码为 RND-001
    And 文件不存在 路径为 never.out

  @contract(rnd_render, 1.1)
  Scenario: 模板文件不存在被拒绝
    When 渲染模板 模板为 no-such.caddy 输出为 never2.out
    Then 退出码为 1
    And 语义码为 CORE-FS-001
