# Makefile —— mcp-gw 一键启动（收敛：全部包装既有已验收机制，零新逻辑）
#
# 规范：docs/global/11-开发与构建规范.md §3（M1 目标集 / M2 变量区 / M3 零新逻辑 / M4 位置）
# 用法：make config（=生成 sample 副本 mcp-gw.yaml）→ 填写 → make up
# 配置唯一源：mcp-gw.yaml（不入公开仓；语义键经 scripts/gw-yaml-to-vars.py 单一映射实现）
# 前置：docker 可用；ghcr 公共镜像可匿名拉取；gateway 按 label 动态发现本服务（/mcp/* 反代）
#
# 渲染胶水（M3 最小接线）：gw-yaml-to-vars.py MAPPING 要求 15 语义键全集（缺任一键
# 快速失败）；mcp-gw.sample.yaml 全量审计（需求方 2026-12-26 拍板）后仅保留 mcp-gw
# 实消费键——缺失的映射语义键由本 Makefile 在渲染前注入中性缺省（组网件全关/
# gateway 遗留键缺省），用户面配置保持最小且映射契约不破。
#
# 验收：bats solutions/mcp-gw/tests/mcp-gw.bats（8 用例，全部只读断言）

SOLUTION      := mcp-gw
DEPLOY_ROOT   ?= $(HOME)/ai-infra
SOL_DIR       := $(DEPLOY_ROOT)/$(SOLUTION)
CERTS         := $(SOL_DIR)/certs
CONFIG_YAML   ?= $(CURDIR)/mcp-gw.yaml
RENDER_INPUT  := $(SOL_DIR)/render-input.yaml
VARS_SCRIPT   := $(CURDIR)/../../scripts/gw-yaml-to-vars.py
ANSWERS       := $(CURDIR)/deploy/answers.env
DEPLOY_CLI    := $(CURDIR)/../../solutions/gateway/deploy-suite/cli.sh

# M2 变量区（缺省=探测/登记值；正式值以 mcp-gw.yaml 唯一源为准——从 YAML 读取零硬编码）
# 端口两类（需求方 2026-12-26 拍板）：CONTAINER_PORT=容器内端口；ports 对外映射默认空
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
	@echo "  make certs   - 自签证书缺失生成（复用 certgen.sh，产物=部署根 mcp-gw/certs/）"
	@echo "  make up      - 语义键映射+deploy_suite_run 部署（PUID/PGID 归一，容器内全进程宿主身份）"
	@echo "  make check   - 同 up 且强制 preflight（--skip-preflight=false）"
	@echo "  make reload  - 重渲染映射+重启容器（热加载等价；路由 label 经 gateway 动态发现）"
	@echo "  make logs    - 容器日志"
	@echo "  make down    - 停止并移除容器（卷/证书/配置保留）"
	@echo "变量: PUID/PGID=auto|数值  IMAGE  CONTAINER_PORT  CONFIG_YAML  DEPLOY_ROOT"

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
# gw-yaml-to-vars.py MAPPING 15 键全集：sample 精简后缺省注入清单如下（组网件全关）。
# SOLUTION/CONTAINER_NAME 不在此层（映射输出后以权威值覆盖——见胶水②）。
render-input: $(CONFIG_YAML)
	@mkdir -p $(SOL_DIR)
	@cp $(CONFIG_YAML) $(RENDER_INPUT); \
	chmod 600 $(RENDER_INPUT); \
	for kv in 'https_port: $(CONTAINER_PORT)' 'vpn_port: 9999' 'puid: auto' 'pgid: auto' 'sock_ro: false' 'selfcheck_port: 9998' 'network: ai-infra-net' 'site_domain: mcp-gw.lan' 'tls_cert: /etc/mcp-gw/certs/mcp-gw.crt' 'tls_key: /etc/mcp-gw/certs/mcp-gw.key'; do \
		k=$${kv%%:*}; \
		grep -qE "^$${k}:" $(RENDER_INPUT) || printf '%s\n' "$$kv" >> $(RENDER_INPUT); \
	done; \
	grep -qE '^components:' $(RENDER_INPUT) || printf 'components:\n  tailscale: false\n  easytier: false\n  cloudflared: false\n  vpn: none\n' >> $(RENDER_INPUT)
	@echo "渲染输入就绪（映射语义键补全）: $(RENDER_INPUT)"

# 渲染胶水②：answers 合成（顺序=权威覆盖序：answers 基线 → 映射产物 → 方案权威值）
# SOLUTION/CONTAINER_NAME/PORT/PROBE 由 Makefile 权威落定（用户 yaml 不暴露这些键）；
# PUID/PGID auto=宿主 id -u/id -g 探测（M2）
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
	@echo "answers 合成完成: $(SOL_DIR)/config.yaml（0600——站点凭证零入库红线）"

up: certs answers
	@/bin/sh $(DEPLOY_CLI) deploy_suite_run \
		--deploy-root $(DEPLOY_ROOT) \
		--solution $(SOLUTION) \
		--config $(SOL_DIR)/config.yaml
	@echo "mcp-gw 已部署（容器内 MCP:$(CONTAINER_PORT)；宿主经 gateway /mcp 反代访问）"

check: certs answers
	@/bin/sh $(DEPLOY_CLI) deploy_suite_run \
		--deploy-root $(DEPLOY_ROOT) \
		--solution $(SOLUTION) \
		--config $(SOL_DIR)/config.yaml \
		--skip-preflight=false

down:
	@docker rm -f mcp-gw 2>/dev/null || true
	@echo "mcp-gw 容器已移除（certs/config.yaml 保留）"

logs:
	@docker logs --tail 100 -f mcp-gw

reload: answers
	@docker restart mcp-gw
	@echo "mcp-gw 已重渲染+重启（entrypoint 重新归一 PUID/PGID；路由 label 经 gateway 动态发现生效）"
