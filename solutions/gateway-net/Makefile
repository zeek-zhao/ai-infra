# Makefile —— gateway-net compose 薄层（v8：每目标一行调用 scripts/ 脚本——零逻辑）
# 八目标：config/certs/env/up/reload/down/logs/check（check=三探针+总检加总——plan.md P4）
# 前置：config →（需求方填写 gateway-net.yaml）→ env → up → check；down/logs 需 .env 已渲染。
SOL_DIR := $(CURDIR)
SCRIPTS := $(SOL_DIR)/scripts
COMPOSE := docker compose --env-file $(SOL_DIR)/compose/.env -f $(SOL_DIR)/compose/docker-compose.yml

.PHONY: config certs env up reload down logs check

config:
	@cp -nv $(SOL_DIR)/gateway-net.sample.yaml $(SOL_DIR)/gateway-net.yaml && echo "[config] gateway-net.yaml 就绪（样本复制或已存在——按逐项注释填写，凭据来源 docs/design.md §7）"

certs:
	@bash $(SCRIPTS)/orchestrate/cert-gen.sh $(SOL_DIR)

env:
	@python3 $(SCRIPTS)/config/env-render.py $(SOL_DIR)/gateway-net.yaml $(SOL_DIR)/compose/.env

up:
	@bash $(SCRIPTS)/orchestrate/net-up.sh $(SOL_DIR)

reload:
	@bash $(SCRIPTS)/orchestrate/net-reload.sh $(SOL_DIR)

down:
	@$(COMPOSE) down

logs:
	@$(COMPOSE) logs -f --tail=100 gateway-net

check:
	@bash $(SCRIPTS)/check/gateway-net-check.sh $(SOL_DIR)
