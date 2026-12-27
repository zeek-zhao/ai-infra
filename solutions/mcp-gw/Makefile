# Makefile —— mcp-gw 一键启动（收敛：全部包装既有已验收机制，零新逻辑）
#
# 规范：docs/global/11-开发与构建规范.md §3（M1 目标集 / M2 变量区 / M3 零新逻辑 / M4 位置）
# 用法：make config（=生成 sample 副本 mcp-gw.yaml）→ 填写 → make up
#       或外部凭证直读：make up CONFIG_YAML=/home/jenkins/.zeek/.secrets/mcp-gw.yaml
# 配置唯一源：mcp-gw.yaml（不入公开仓；语义键经 scripts/gw-yaml-to-vars.py 单一映射实现）
# 输出收敛（需求方 2026-12-27 拍板 5b）：部署态产出（report/certs/state/config/render/
# 日志）统一落 solutions/mcp-gw/output/（不入库）；终端输出精简——只留部署结果/
# 访问入口/逐站测试指引（拍板 5a），全过程日志在 output/deploy.log
# 验收：bats solutions/mcp-gw/tests/mcp-gw.bats（13 用例，全部只读断言）

SOLUTION      := mcp-gw
DEPLOY_ROOT   ?= $(CURDIR)/output
OUTPUT_DIR    := $(DEPLOY_ROOT)
SOL_DIR       := $(DEPLOY_ROOT)/$(SOLUTION)
CERTS         := $(SOL_DIR)/certs
DEPLOY_LOG    := $(OUTPUT_DIR)/deploy.log
CONFIG_YAML   ?= $(CURDIR)/mcp-gw.yaml
RENDER_INPUT  := $(SOL_DIR)/render-input.yaml
VARS_SCRIPT   := $(CURDIR)/../../scripts/gw-yaml-to-vars.py
ANSWERS       := $(CURDIR)/deploy/answers.env
DEPLOY_CLI    := $(CURDIR)/../../solutions/gateway/deploy-suite/cli.sh

# M2 变量区（缺省=探测/登记值；正式值以 mcp-gw.yaml 唯一源为准——从 YAML 读取零硬编码）
# 端口两类（需求方 2026-12-27 拍板）：CONTAINER_PORT=容器内端口；ports 对外映射默认注释态
# PUID/PGID 可取值 auto | 数值：auto=宿主 id -u/id -g 探测（make 时解析）
# 注：赋值行不加行内注释——make 保留 # 前尾随空格，会破坏 auto 等值比较
IMAGE             ?= ghcr.io/zeek-zhao/ai-infra/mcp-gw:stable
CONTAINER_PORT    ?= 8888
PUID              ?= auto
PGID              ?= auto

ifeq ($(strip $(PUID)),auto)
PUID_EFF := $(shell id -u)
else
PUID_EFF := $(strip $(PUID))
endif
ifeq ($(strip $(PGID)),auto)
PGID_EFF := $(shell id -g)
else
PGID_EFF := $(strip $(PGID))
endif

# 部署声明探针（容器内端口连通性；CONTAINER_PORT 同源——no # / $$ 字符，单引号安全）
PROBE := bash -c "for i in 1 2 3 4 5 6 7 8 9 10; do (exec 3<>/dev/tcp/127.0.0.1/$(CONTAINER_PORT)) 2>/dev/null && exit 0; sleep 1; done; exit 1"

.PHONY: up down logs certs check reload config help

help:
	@echo "mcp-gw 一键启动目标集（规范 11 M1）:"
	@echo "  make config  - 生成 sample 副本 mcp-gw.yaml（配置唯一源，填写后 make up）"
	@echo "  make certs   - 自签证书缺失生成（复用 certgen.sh，产物=output/mcp-gw/certs/）"
	@echo "  make up      - 语义键映射+deploy_suite_run 部署（PUID/PGID 归一；输出收敛 output/）"
	@echo "  make check   - 同 up 且强制 preflight（--skip-preflight=false）"
	@echo "  make reload  - 重渲染映射+重启容器（凭证/配置生效；路由 label 经 gateway 动态发现）"
	@echo "  make logs    - 容器日志"
	@echo "  make down    - 停止并移除容器（卷/证书/配置保留）"
	@echo "变量: CONFIG_YAML(外部凭证路径可直读) PUID/PGID=auto|数值 IMAGE CONTAINER_PORT DEPLOY_ROOT"

config:
	@if [ -f "$(CONFIG_YAML)" ]; then \
		echo "mcp-gw.yaml 已在位（不动已有配置）: $(CONFIG_YAML)"; \
	else \
		cp $(CURDIR)/mcp-gw.sample.yaml $(CONFIG_YAML); \
		echo "已生成副本（请填写后 make up）: $(CONFIG_YAML)"; \
	fi

certs:
	@mkdir -p $(CERTS)
	@bash $(CURDIR)/../../docker/gateway/certgen.sh $(CERTS) mcp-gw.ai-infra.lan

# 渲染胶水①：映射语义键补全（仅注入用户 yaml 缺失的键——用户值权威不被覆盖）。
# gw-yaml-to-vars.py MAPPING 15 键全集 + OPTIONAL services.*：sample 精简后缺省注入
# 清单如下（组网件全关/gateway 遗留键缺省）。SOLUTION/CONTAINER_NAME 不在此层。
render-input: $(CONFIG_YAML)
	@mkdir -p $(SOL_DIR)
	@cp $(CONFIG_YAML) $(RENDER_INPUT); \
	chmod 600 $(RENDER_INPUT); \
	for kv in 'https_port: $(CONTAINER_PORT)' 'vpn_port: 9999' 'puid: auto' 'pgid: auto' 'sock_ro: false' 'selfcheck_port: 9998' 'network: ai-infra-net' 'site_domain: mcp-gw.lan' 'tls_cert: /etc/mcp-gw/certs/mcp-gw.crt' 'tls_key: /etc/mcp-gw/certs/mcp-gw.key'; do \
		k=$${kv%%:*}; \
		grep -qE "^$${k}:" $(RENDER_INPUT) || printf '%s\n' "$$kv" >> $(RENDER_INPUT); \
	done; \
	grep -qE '^components:' $(RENDER_INPUT) || printf 'components:\n  tailscale: false\n  easytier: false\n  cloudflared: false\n  vpn: none\n' >> $(RENDER_INPUT)

# 渲染胶水②：answers 合成（顺序=权威覆盖序：answers 基线 → 映射产物 → 方案权威值）；
# github token 非空时双键注入；全链落盘 0600（凭证零入库红线的落盘侧配套）
answers: render-input
	@cat $(ANSWERS) > $(SOL_DIR)/config.yaml
	@python3 $(VARS_SCRIPT) $(RENDER_INPUT) >> $(SOL_DIR)/config.yaml
	@sed -i -e "s/^PUID=auto$$/PUID=$(PUID_EFF)/" -e "s/^PGID=auto$$/PGID=$(PGID_EFF)/" $(SOL_DIR)/config.yaml
	@printf 'SOLUTION=%s\nCONTAINER_NAME=%s\nPORT=%s\n' '$(SOLUTION)' '$(SOLUTION)' '$(CONTAINER_PORT)' >> $(SOL_DIR)/config.yaml
	@printf 'PROBE=%s\n' '$(PROBE)' >> $(SOL_DIR)/config.yaml
	@TOKEN_VAL=$$(awk -F': ' '$$1=="  github_mcp_token" {print $$2}' $(CONFIG_YAML) | head -1 | tr -d '"'); \
	if [ -n "$$TOKEN_VAL" ]; then \
		printf 'GITHUB_MCP_TOKEN=%s\nGITHUB_PERSONAL_ACCESS_TOKEN=%s\n' "$$TOKEN_VAL" "$$TOKEN_VAL" >> $(SOL_DIR)/config.yaml; \
	fi
	@chmod 600 $(SOL_DIR)/config.yaml

up: certs answers
	@mkdir -p $(OUTPUT_DIR)
	@/bin/sh $(DEPLOY_CLI) deploy_suite_run \
		--deploy-root $(DEPLOY_ROOT) \
		--solution $(SOLUTION) \
		--config $(SOL_DIR)/config.yaml \
		> $(DEPLOY_LOG) 2>&1 || { echo "── mcp-gw 部署失败（末尾日志如下，全文: $(DEPLOY_LOG)）──"; tail -12 $(DEPLOY_LOG); exit 1; }
	@echo "── mcp-gw 部署完成 ──"
	@echo "访问入口 : 经 gateway /mcp 反代（容器内 MCP:$(CONTAINER_PORT)；局域网直连见 TESTING.md §6）"
	@echo "逐站测试 : bats $(CURDIR)/tests/mcp-gw.bats（13 用例含 L3 真实调用；分站可复制命令见 TESTING.md §4）"
	@echo "报告/日志 : $(DEPLOY_ROOT)/report.md | $(DEPLOY_LOG)"

check: certs answers
	@mkdir -p $(OUTPUT_DIR)
	@/bin/sh $(DEPLOY_CLI) deploy_suite_run \
		--deploy-root $(DEPLOY_ROOT) \
		--solution $(SOLUTION) \
		--config $(SOL_DIR)/config.yaml \
		--skip-preflight=false \
		> $(DEPLOY_LOG) 2>&1 || { echo "── mcp-gw check 失败（末尾日志）──"; tail -12 $(DEPLOY_LOG); exit 1; }
	@echo "── mcp-gw check 通过（preflight+部署+探针，详见 $(DEPLOY_ROOT)/report.md）──"

down:
	@docker rm -f mcp-gw 2>/dev/null || true
	@echo "mcp-gw 容器已移除（output/ 产出保留）"

logs:
	@docker logs --tail 100 -f mcp-gw

reload: answers
	@docker restart mcp-gw >/dev/null
	@echo "── mcp-gw 已重载（凭证/配置生效：容器 env 重读；路由 label 经 gateway 动态发现生效）──"
