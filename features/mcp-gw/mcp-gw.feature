# Requirement: （mcp-gw 组件无独立 REQ-CORE 条目；需求依据 = docs/global/nodes/mcp-gw.md + docs/global/11-开发与构建规范.md M1-M5/Y1-Y3 + 需求方 2026-12-26 拍板 7 项；契约标签暂缺——@contract 绑定待契约登记后补）
Feature: mcp-gw 一键启动与 UID/GID 归一
  配置唯一源 sample → 映射渲染全链（结构级）；
  make up 部署常驻 + 容器内全部进程以宿主身份运行（运行时级）；
  supergateway sse 监听 + 四站 MCP 只读握手；
  /data 宿主权限可写。
  运行时场景前置：make up 已部署（镜像为 CI 构建产物——本地只拉不编）。

  Scenario: 配置唯一源 sample 映射渲染全链
    Given mcp 配置样例已就绪
    When 执行配置映射渲染
    Then 退出码为 0
    And answers 含宿主 PUID 与容器端口
    And 渲染声明无未填充占位符

  Scenario: make config 生成 sample 副本
    When 执行 make config
    Then 退出码为 0
    And 配置副本与 sample 一致

  Scenario: 部署常驻容器 Up
    Given mcp 容器已部署
    Then 容器运行中

  Scenario: UID/GID 归一对齐宿主身份
    Given mcp 容器已部署
    Then 容器运行用户 uid 与宿主一致
    And 容器运行用户 gid 与宿主一致

  Scenario: supergateway sse 监听
    Given mcp 容器已部署
    Then 容器日志含 supergateway 启动标志
    And 容器内 mcp 端口可连通

  Scenario: github-mcp 只读调用
    Given mcp 容器已部署
    When mcp 握手 github-mcp
    Then 退出码为 0
    And 握手响应含 serverInfo
    And 只读检索返回 JSON-RPC

  Scenario: gerrit-mcp stdio 握手
    Given mcp 容器已部署
    When mcp 握手 gerrit-mcp
    Then 退出码为 0
    And 握手响应含 serverInfo

  Scenario: mcp-atlassian stdio 握手
    Given mcp 容器已部署
    When mcp 握手 atlassian-mcp
    Then 退出码为 0
    And 握手响应含 serverInfo

  Scenario: npm 站 jenkins-mcp 握手
    Given mcp 容器已部署
    When mcp 握手 jenkins-mcp
    Then 退出码为 0
    And 握手响应含 serverInfo

  Scenario: /data 宿主权限可写
    Given mcp 容器已部署
    Then 容器用户可写可删 data
