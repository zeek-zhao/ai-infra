# Makefile —— gateway-app compose 薄层（②定稿双实例：A 链+B 链 *-host 目标族；零逻辑一行调用）
# A 链：config/env/up/check/reload/down/logs（证书目标裁撤——证书=net 产出卷消费）
# B 链：env-host/up-host/check-host/reload-host/down-host/logs-host（同款 net 双链）
SOL_DIR      := $(CURDIR)
SCRIPTS      := $(SOL_DIR)/scripts
CONFIG_YAML  ?= $(SOL_DIR)/gateway-app.yaml
COMPOSE      := docker compose -p gateway-app --env-file $(SOL_DIR)/compose/.env -f $(SOL_DIR)/compose/docker-compose.yml
COMPOSE_HOST := docker compose -p gateway-app-host --env-file $(SOL_DIR)/compose/.env.host -f $(SOL_DIR)/compose/docker-compose.yml -f $(SOL_DIR)/compose/compose.host.yml -f $(SOL_DIR)/compose/compose.host-override.yml

.PHONY: config env up check reload down logs help env-host up-host check-host reload-host down-host logs-host

config:
	@cp -n $(SOL_DIR)/gateway-app.sample.yaml $(CONFIG_YAML) && echo "[config] gateway-app.yaml 就绪（样本复制或已存在——按逐项注释填写；凭据来源 docs/design.md §7——本域零凭据键）"
env:
	@python3 $(SCRIPTS)/config/env-render.py $(CONFIG_YAML) $(SOL_DIR)/compose/.env shared
env-host:
	@python3 $(SCRIPTS)/config/env-render.py $(CONFIG_YAML) $(SOL_DIR)/compose/.env.host host
up:
	@bash $(SCRIPTS)/orchestrate/app-up.sh $(SOL_DIR) shared
up-host:
	@bash $(SCRIPTS)/orchestrate/app-up.sh $(SOL_DIR) host
check:
	@NET_CT_NAME=gateway-app bash $(SCRIPTS)/check/gateway-app-check.sh $(SOL_DIR)
check-host:
	@NET_CT_NAME=gateway-app-host bash $(SCRIPTS)/check/gateway-app-check.sh $(SOL_DIR)
reload:
	@bash $(SCRIPTS)/orchestrate/app-reload.sh $(SOL_DIR) shared
reload-host:
	@bash $(SCRIPTS)/orchestrate/app-reload.sh $(SOL_DIR) host
down:
	@$(COMPOSE) down
down-host:
	@$(COMPOSE_HOST) down
logs:
	@$(COMPOSE) logs -f --tail=100 gateway-app
logs-host:
	@$(COMPOSE_HOST) logs -f --tail=100 gateway-app
help:
	@echo "make config        生成 gateway-app.yaml（sample 副本）"
	@echo "make env           渲染 compose/.env（A 实例 shared——双实例参数化）"
	@echo "make up            A 实例起（种子时序链：discover 先起→判据→caddy 后起）"
	@echo "make check         A 实例总检（容器/双探针/卷消费态）"
	@echo "make reload        A 实例热生效（重渲染+强制重建）"
	@echo "make down / logs   A 实例停止 / 日志跟随"
	@echo "make env-host      渲染 compose/.env.host（B 实例 host——强制覆写）"
	@echo "make up-host       B 实例起（gateway-app-host 独立栈——消费 gateway-net-host-data）"
	@echo "make check-host    B 实例总检（NET_CT_NAME 覆写同款 net 口径）"
	@echo "make reload-host / down-host / logs-host   B 实例热生效 / 停止 / 日志"
