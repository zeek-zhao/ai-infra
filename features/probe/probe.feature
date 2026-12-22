# Requirement: （REQ 待需求方确认——阶段 B 需求方计划书确认范围；依据 docs/global/05-镜像体系需求.md D26「探测最新并回写登记表」、W2「浮动 tag 首跑实测 digest 回填登记表」与 docs/global/06-镜像体系交接.md）
Feature: version-probe 版本探测与回写
  探测报告（组件→上游最新→登记现值→CHANGED/UNCHANGED 状态行）；
  --write 回写登记表幂等（无变化零 diff）；
  W2 浮动 tag digest 解析（buildx imagetools inspect 输出→manifest digest）；
  探测源不可达 → PRB-001。

  背景：探测源三类——①GitHub latest release API ②官方 dist index（nodejs/
  rust-lang/go.dev）③registry 浮动 tag digest。离线模式（--offline）以
  scripts/version-probe.d/fixtures/ 夹具驱动确定性测试。

  @contract(pr_probe_report, 0)
  Scenario: 离线探测报告格式行
    When 探测版本 离线
    Then 退出码为 0
    And 报告行含组件 caddy 状态 CHANGED
    And 报告行含组件 go 状态 CHANGED

  @contract(pr_probe_report, 0)
  Scenario: 报告行四段结构（组件/上游/现值/状态）
    When 探测版本 离线
    Then 退出码为 0
    And 报告行格式合法 caddy

  @contract(pr_probe_write, 0)
  Scenario: --write 回写幂等（二跑零 diff）
    Given 登记表副本已就绪
    When 探测版本 离线 回写
    Then 退出码为 0
    And 登记表已回写 node
    When 再次探测版本 离线 回写
    Then 退出码为 0
    And 报告行含组件 node 状态 UNCHANGED
    And 两次回写零 diff

  @contract(pr_probe_digest, 0)
  Scenario: W2 浮动 tag digest 解析
    When 探测 digest 离线 镜像为 nginx
    Then 退出码为 0
    And 输出 digest 为 sha256 前缀

  @contract(pr_probe_report, 1)
  Scenario: 探测源不可达 PRB-001
    When 探测版本 离线 缺夹具 tailscale
    Then 退出码为 3
    And 语义码为 PRB-001
