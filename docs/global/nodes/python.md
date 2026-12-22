# Dockerfile.python

| 项 | 值 |
|---|---|
| FROM | core |
| 职责 | Python 工具链 + 质量工具集 |
| tag | stable / stable-<yyyymmdd>（retain 3） |
| 体积策略 | venv 优先（PEP 668），pip 缓存即装即清；科学计算全家桶**不进本层** |
| 来源映射 | 吸收 docker/ubuntu24.04 base 的 pip 段（TUNA→ARG 化） |
| 状态 | 待需求方核对 |

## 装什么
- python3（26.04 = 3.14.3）、python3-venv、python3-pip、python3-dev、python-is-python3
- 质量工具（pipx/venv 或 --break-system-packages 二选一，待定）：ruff、mypy、black、flake8、autopep8、pylint、isort、yamllint、shellcheck-py、pre-commit、commitizen、conventional-pre-commit
- 测试归 Dockerfile.test，不在本层

## 待确认
- 质量工具装系统位还是 pipx 隔离（体积/升级便利权衡）
- TF/numpy/pandas 等科学栈按需另立 Dockerfile.python-ds（未列入图）
