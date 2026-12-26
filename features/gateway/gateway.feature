# Requirement: （gateway 组件与入口联动无独立 REQ-CORE 条目；需求依据 = docs/global/03-核心库需求.md §4.3、G-a 拍板 Caddy 入口片段联动、errors.yaml CORE-NET-001/DK-CMP-001 与 contracts/gateway.yaml，待需求方确认）
Feature: 组件化网关与入口联动渲染
  全关默认 = 纯局域网 Caddy 基线（无组件入口）且 caddy validate 过；
  启用 homepage → Caddy 含 3000 入口 + services.yaml 同源生成；
  tailscale+easytier 共存 → 两片段拼装 + authkey 经 token_get 引用（零明文，不真实认证 TS）；
  cloudflared → 片段 + token 经 token_get:CF_KEY（不真实建 tunnel）；
  vpn 双形态配置各一条；渲染幂等复验

  @contract(gw_render_entries, 0)
  Scenario: 全关默认输出纯基线且无组件入口
    Given 已就绪 caddy
    Given 网关启用集已就绪 全关
    When 渲染入口 输出为 caddy.out
    Then 退出码为 0
    And 渲染输出不含组件片段标记

  @contract(gw_render_entries, 0)
  Scenario: 渲染幂等复验
    Given 已就绪 caddy
    Given 网关启用集已就绪 全关
    When 渲染入口 输出为 idem1.out
    And 渲染输出含 HTTPS 站点段
    And 再次渲染入口 输出为 idem2.out
    Then 退出码为 0
    And 两次渲染 byte 一致

  @contract(gw_render_entries, 0)
  Scenario: 启用 homepage 联动渲染 3000 入口与 services.yaml 同源
    Given 已就绪 caddy
    Given 网关启用集已就绪 homepage
    When 渲染入口 输出为 caddy.out services 输出为 services.yaml
    Then 退出码为 0
    And 渲染输出含片段标记 homepage
    And 渲染输出含 HTTPS 站点段
    And 渲染输出含 3000
    And services 同源生成含 homepage

  @contract(gw_render_entries, 0)
  Scenario: tailscale 与 easytier 共存拼装且 authkey 引用零明文
    Given 网关启用集已就绪 tailscale easytier
    When 渲染入口 输出为 caddy.out 清单输出为 components.env
    Then 退出码为 0
    And 渲染输出含片段标记 tailscale
    And 渲染输出含片段标记 easytier
    And 清单含凭据引用 TAILSCALE_AUTHKEY_SOURCE 值为 token_get:TS_AUTHKEY

  @contract(gw_render_entries, 0)
  Scenario: cloudflared 入口与 token 引用零明文
    Given 网关启用集已就绪 cloudflared
    When 渲染入口 输出为 caddy.out 清单输出为 components.env
    Then 退出码为 0
    And 渲染输出含片段标记 cloudflared
    And 清单含凭据引用 CLOUDFLARED_TOKEN_SOURCE 值为 token_get:CF_KEY

  @contract(gw_render_entries, 0)
  Scenario: vpn 形态① exit-node 配置生成
    Given 网关启用集已就绪 vpn exit-node
    When 渲染入口 输出为 caddy.out 清单输出为 components.env
    Then 退出码为 0
    And 渲染输出含片段标记 vpn (exit-node)
    And 清单含 VPN_MODE 值为 exit-node

  @contract(gw_render_entries, 0)
  Scenario: vpn 形态② upstream 配置生成
    Given 网关启用集已就绪 vpn upstream
    When 渲染入口 输出为 caddy.out 清单输出为 components.env
    Then 退出码为 0
    And 渲染输出含片段标记 vpn (upstream)
    And 渲染输出含 198.18.0.99:9000

  @contract(gw_render_entries, 1)
  Scenario: vpn 模式非法被拒绝
    Given 网关启用集已就绪 vpn 非法
    When 渲染入口 输出为 caddy.out
    Then 退出码为 1
    And 语义码为 DK-CMP-001

  @contract(gw_validate, 0)
  Scenario: 渲染产物 caddy validate 通过
    Given 已就绪 caddy
    Given 网关启用集已就绪 homepage
    When 渲染入口 输出为 caddy.out
    And 校验渲染产物
    Then 退出码为 0

  @contract(gw_component_start, 0)
  Scenario: caddy 组件启动（validate 前置 + 后台运行）
    Given 已就绪 caddy
    Given 网关启用集已就绪 全关
    When 渲染入口 输出为 caddy.out
    And 启动组件 caddy
    Then 退出码为 0
    And 组件进程在跑 caddy
    When 停止组件 caddy
    Then 退出码为 0
    And 组件进程已停 caddy

  @contract(gw_component_stop, 0)
  Scenario: 组件停止幂等
    When 停止组件 caddy
    Then 退出码为 0

  Scenario: certgen 自签证书生成（R-C：全程 HTTPS 产物落部署根不入库）
    Given certgen 脚本入库且可执行
    When 生成自签证书到状态目录
    Then 退出码为 0
    And 证书与私钥产物在位

  Scenario: 自检守护进程 /selfcheck 报告页（R-A：统一质检中心）
    Given 自检守护进程入库且语法正确
    When 触发自检报告生成
    Then 退出码为 0
    And 报告页含统一质检标题

  Scenario: 容器常驻（秒退修复——entrypoint 前台链）
    Given gateway 镜像已构建
    When 启动 gateway 容器并等待 3 秒
    Then 退出码为 0
    And 容器仍在运行

  Scenario: docker.sock 只读挂载断言（R-A 标签发现通道）
    Given gateway 声明含 sock_ro=true
    When 渲染拉起参数（sock_ro 启用）
    Then 退出码为 0
    And 拉起参数含只读 sock 挂载

  Scenario: 入口烘焙基线端口参数化与路由顺序（批 2 F1/F2）
    Given 自检守护进程入库且语法正确
    When 触发自检报告生成
    Then 退出码为 0
    And 烘焙基线含 GW_HTTPS_PORT 参数化
    And 烘焙基线 handle 路由先于兜底 respond

  @contract(route-sync, 60)
  Scenario: 带标签夹具后起路由自动出现
    Given 网关运行时已就绪
    When 带标签夹具容器启动
    And 等待动态发现巡检
    Then 路由自动出现且内容反代实测
    And 运行时清理

  @contract(route-sync, 60)
  Scenario: 夹具移除路由消失
    Given 网关运行时已就绪
    When 带标签夹具容器启动
    And 等待动态发现巡检
    Then 路由自动出现且内容反代实测
    When 夹具移除
    Then 路由消失
    And 运行时清理

  @contract(makefile-up, 60)
  Scenario: make up 部署容器常驻且 HTTPS 服务可用（宿主语境；嵌套 docker 测试容器挂载源宿主路径限制——集成代理宿主复验）
    Given Makefile 配置变量已就绪
    When 执行 make up
    Then 容器 Up
    And HTTPS homepage 200
    And /selfcheck 报告 200

  @contract(makefile-down, 0)
  Scenario: make down 移除容器（宿主语境同上）
    Given gateway 容器 Up
    When 执行 make down
    Then 容器移除
