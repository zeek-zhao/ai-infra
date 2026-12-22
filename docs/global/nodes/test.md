# Dockerfile.test

| 项 | 值 |
|---|---|
| FROM | core |
| 职责 | 测试执行环境（CI/本地跑测） |
| tag | stable / stable-<yyyymmdd>（retain 3） |
| 体积策略 | pytest 系经 venv 安装 |
| 来源映射 | 新增（吸收 docker/ubuntu24.04 pip 段中的测试件） |
| 状态 | 待需求方核对 |

## 装什么
- bats（apt，26.04 实测 1.13.0）
- pytest、pytest-bdd、allure-pytest
- shellcheck（apt）

## 冒烟
- pytest --version && bats --version
