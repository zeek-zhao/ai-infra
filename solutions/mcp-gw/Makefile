# Makefile —— mcp-gw 一键启动（收敛：全部包装既有已验收机制，零新逻辑）
#
# 规范：docs/global/11-开发与构建规范.md §3（M1 目标集 / M2 变量区 / M3 零新逻辑 / M4 位置）
# 用法：make config（=生成 sample 副本 mcp-gw.yaml）→ 填写 → make up
# 配置唯一源：mcp-gw.yaml（不入公开仓；语义键经 scripts/gw-yaml-to-vars.py 单一映射实现）
# 前置：docker 可用；ghcr 公共镜像可匿名拉取；gateway 按 label 动态发现本服务（/mcp/* 反代）
#
# 验收：bats solutions/mcp-gw/tests/mcp-gw.bats（8 用例，全部只读断言）

SOLUTION      := mcp-gw
DEPLOY_ROOT   ?= $(HOME)/ai-infra
SOL_DIR       := $(DEPLOY_ROOT)/$(SOLUTION)
CERTS         := $(SOL_DIR)/certs
CONFIG_YAML   ?= $(CURDIR)/mcp-gw.yaml
VARS_SCRIPT   := $(CURDIR)/../../scripts/gw-yaml-to-vars.py
ANSWERS       := $(CURDIR)/deploy/answers.env
DEPLOY_CLI    := $(CURDIR)/../../solutions/gateway/deploy-suite/cli.sh

# M2 变量区（缺省=探测/登记值；正式值以 mcp-gw.yaml 唯一源为准——从 YAML 读取零硬编码）
# PUID/PGID 可取值 auto | 数值：auto=宿主 id -u/id -g 探测（make 时解析）
# 注：赋值行不加行内注释——make 保留 # 前尾随空格，会破坏 auto 等值比较
IMAGE         ?= ghcr.io/zeek-zhao/ai-infra/mcp-gw:stable
MCP_PORT      ?= 8888
PUID          ?= auto
PGID          ?= auto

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
	@echo "变量: PUID/PGID=auto|数值  IMAGE  MCP_PORT  CONFIG_YAML  DEPLOY_ROOT"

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

# 渲染接线（M3：包装既有映射脚本+部署套件）：answers 基线 → 映射产物（YAML 键权威覆盖）→
# auto 解析为宿主 uid/gid（PUID/PGID 传导容器 env → entrypoint 归一）
up: certs
	@test -f $(CONFIG_YAML) || { echo "缺配置 $(CONFIG_YAML)：先 make config 生成副本并填写"; exit 1; }
	@mkdir -p $(SOL_DIR)
	@cat $(ANSWERS) > $(SOL_DIR)/config.yaml
	@python3 $(VARS_SCRIPT) $(CONFIG_YAML) >> $(SOL_DIR)/config.yaml
	@sed -i -e "s/^PUID=auto$$/PUID=$(PUID_EFF)/" -e "s/^PGID=auto$$/PGID=$(PGID_EFF)/" $(SOL_DIR)/config.yaml
	@/bin/sh $(DEPLOY_CLI) deploy_suite_run \
		--deploy-root $(DEPLOY_ROOT) \
		--solution $(SOLUTION) \
		--config $(SOL_DIR)/config.yaml
	@echo "mcp-gw 已部署（容器内 MCP:$(MCP_PORT)；宿主经 gateway /mcp 反代访问）"

check: certs
	@test -f $(CONFIG_YAML) || { echo "缺配置 $(CONFIG_YAML)：先 make config 生成副本并填写"; exit 1; }
	@mkdir -p $(SOL_DIR)
	@cat $(ANSWERS) > $(SOL_DIR)/config.yaml
	@python3 $(VARS_SCRIPT) $(CONFIG_YAML) >> $(SOL_DIR)/config.yaml
	@sed -i -e "s/^PUID=auto$$/PUID=$(PUID_EFF)/" -e "s/^PGID=auto$$/PGID=$(PGID_EFF)/" $(SOL_DIR)/config.yaml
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

reload:
	@test -f $(CONFIG_YAML) || { echo "缺配置 $(CONFIG_YAML)：先 make config 生成副本并填写"; exit 1; }
	@mkdir -p $(SOL_DIR)
	@cat $(ANSWERS) > $(SOL_DIR)/config.yaml
	@python3 $(VARS_SCRIPT) $(CONFIG_YAML) >> $(SOL_DIR)/config.yaml
	@sed -i -e "s/^PUID=auto$$/PUID=$(PUID_EFF)/" -e "s/^PGID=auto$$/PGID=$(PGID_EFF)/" $(SOL_DIR)/config.yaml
	@docker restart mcp-gw
	@echo "mcp-gw 已重渲染+重启（entrypoint 重新归一 PUID/PGID；路由 label 经 gateway 动态发现生效）"
