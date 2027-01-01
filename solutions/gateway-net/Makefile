# Makefile —— gateway-net compose 薄层（双实例并发：A=shared 默认 / B=host 形态）
# 每目标一行调用 scripts/ 脚本——零逻辑；B 实例目标统一 -host 后缀。
# A 链：config/derive/env/certs/up/reload/down/logs/check
# B 链：env-host/certs-host/up-host/reload-host/down-host/logs-host/check-host
SOL_DIR      := $(CURDIR)
SCRIPTS      := $(SOL_DIR)/scripts
COMPOSE      := docker compose -p gateway-net --env-file $(SOL_DIR)/compose/.env -f $(SOL_DIR)/compose/docker-compose.yml
COMPOSE_HOST := docker compose -p gateway-net-host --env-file $(SOL_DIR)/compose/.env.host -f $(SOL_DIR)/compose/docker-compose.yml -f $(SOL_DIR)/compose/compose.host.yml -f $(SOL_DIR)/compose/compose.host-override.yml

.PHONY: config derive env env-host certs certs-host up up-host reload reload-host down down-host logs logs-host check check-host

config:
	@cp -nv $(SOL_DIR)/gateway-net.sample.yaml $(SOL_DIR)/gateway-net.yaml && echo "[config] gateway-net.yaml 就绪（样本复制或已存在——按逐项注释填写，凭据来源 docs/design.md §7）"

derive:
	@python3 $(SCRIPTS)/config/et-toml-derive.py $(SOL_DIR)

env:
	@python3 $(SCRIPTS)/config/env-render.py $(SOL_DIR)/gateway-net.yaml $(SOL_DIR)/compose/.env shared

env-host:
	@python3 $(SCRIPTS)/config/env-render.py $(SOL_DIR)/gateway-net.yaml $(SOL_DIR)/compose/.env.host host

certs:
	@bash $(SCRIPTS)/orchestrate/cert-gen.sh $(SOL_DIR) shared

certs-host:
	@bash $(SCRIPTS)/orchestrate/cert-gen.sh $(SOL_DIR) host

up:
	@bash $(SCRIPTS)/orchestrate/net-up.sh $(SOL_DIR) shared

up-host:
	@bash $(SCRIPTS)/orchestrate/net-up.sh $(SOL_DIR) host

reload:
	@bash $(SCRIPTS)/orchestrate/net-reload.sh $(SOL_DIR) shared

reload-host:
	@bash $(SCRIPTS)/orchestrate/net-reload.sh $(SOL_DIR) host

down:
	@$(COMPOSE) down

down-host:
	@$(COMPOSE_HOST) down

logs:
	@$(COMPOSE) logs -f --tail=100 gateway-net

logs-host:
	@$(COMPOSE_HOST) logs -f --tail=100 gateway-net

check:
	@bash $(SCRIPTS)/check/gateway-net-check.sh $(SOL_DIR)

check-host:
	@NET_CT_NAME=gateway-net-host bash $(SCRIPTS)/check/gateway-net-check.sh $(SOL_DIR)
