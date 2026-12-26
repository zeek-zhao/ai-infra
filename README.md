# ai-infra

自托管「AI 开发环境 + 网关」Docker 方案集。
- 全局约定：AGENTS.md
- 需求基线：docs/global/（冻结 tag 形如 req-frozen/<日期>）
- 契约：contracts/；基底与制品登记：config/image-registry.yaml
- 使用文档导航：[人工验收规范](docs/global/07-人工验收规范.md) / [日常使用指南](docs/global/08-日常使用指南.md) / [部署流程图](docs/global/09-部署流程图.md)
- gateway 方案入口：[一键启动 Makefile](solutions/gateway/Makefile) / [方案 README](solutions/gateway/README.md) / [配置样例](solutions/gateway/gateway.sample.yaml)
