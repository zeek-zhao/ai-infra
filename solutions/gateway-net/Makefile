# Makefile —— gateway-net compose 薄层（八命令流；需求方标准命令流）
SOLUTION      := gateway-net
SOL_DIR       := $(CURDIR)
COMPOSE       := docker compose -f $(SOL_DIR)/compose/docker-compose.yml
RUNTIME_DIR   := $(SOL_DIR)/runtime
CERTGEN       := $(SOL_DIR)/../../docker/gateway/certgen.sh

.PHONY: config certs env up down logs check reload help

config:
	@if [ -f "$(SOL_DIR)/gateway-net.yaml" ]; then \\
		echo "已存在: $(SOL_DIR)/gateway-net.yaml（手编后 make up 生效）"; \\
	else \\
		cp "$(SOL_DIR)/gateway-net.sample.yaml" "$(SOL_DIR)/gateway-net.yaml"; \\
		echo "已生成: gateway-net.yaml（按注释填写后 make up）"; \\
	fi

certs:
	@mkdir -p "$(RUNTIME_DIR)/certs"
	@if [ ! -s "$(RUNTIME_DIR)/certs/gateway.crt" ]; then \\
		LAN_IP=$$(hostname -I | cut -d" " -f1); \\
		ET_IP=$$(python3 $(SOL_DIR)/../../scripts/easytier-ip.py $(CONFIG_YAML) 2>/dev/null || echo "10.126.126.10"); \\
		bash $(CERTGEN) "$(RUNTIME_DIR)/certs" gateway.gateway.lan "IP:$$LAN_IP" "IP:$$ET_IP"; \\
	fi

env: certs
	@mkdir -p "$(RUNTIME_DIR)"
	@python3 $(SOL_DIR)/../../scripts/env-render.py $(CONFIG_YAML) /dev/null $(COMPOSE_DIR)/.env 2>/dev/null || \\
		echo "⚠ env 渲染待 impl-29 脚本迁移——当前手动填 compose/.env"

up: certs env
	@set -eu; \\
	set -a; . $(SOL_DIR)/compose/.env; set +a; \\
	mkdir -p $(RUNTIME_DIR)/state/tailscale $(RUNTIME_DIR)/reports/vpn \\
	         $(RUNTIME_DIR)/shared-conf $(RUNTIME_DIR)/certs-ts \\
	         $(RUNTIME_DIR)/logs/gw; \\
	echo "[up] MODE=$(MODE) 网络容器 gateway-net 起动"; \\
	$(COMPOSE) up -d gateway-net; \\
	sleep 10; \\
	echo "[Stage1] done"; \\
	echo "[up] 网关本体 gateway-app 起动"; \\
	$(COMPOSE) up -d gateway-app; \\
	sleep 5; \\
	echo "[Stage2] done"; \\
	echo "── 终态清单 ──"; \\
	docker exec gateway-net supervisorctl status 2>/dev/null || true; \\
	docker exec gateway-app supervisorctl status 2>/dev/null || true

MODE ?= shared
up: certs env

down:
	$(COMPOSE) down

logs:
	$(COMPOSE) logs -f --tail=100

check:
	@bash "$(SOL_DIR)/services/tailscale/ts-check.sh" 2>/dev/null || true
	@bash "$(SOL_DIR)/services/easytier/easytier-check.sh" 2>/dev/null || true
	@bash "$(SOL_DIR)/services/cloudflared/cf-check.sh" 2>/dev/null || true
	@docker ps --format "{{.Names}} {{.Status}}" | grep gateway || true
	@echo "[check] done"

reload: up

help:
	@echo "make config       生成 gateway-net.yaml（sample 副本）"
	@echo "make certs        生成自签证书（多 SAN）"
	@echo "make env          渲染 compose/.env（yaml-vars 同源）"
	@echo "make up           一命令全自动（MODE=shared|host 缺省 shared）"
	@echo "make down         双容器停止"
	@echo "make logs         双容器日志"
	@echo "make check        全检测汇总（TS/ET/CF+容器状态）"
	@echo "make reload       热生效（=重新 up）"
