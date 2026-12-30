# Makefile —— gateway compose 薄层（v4.3 P3 完成；devbox-dsh 同构形态）
# 用法：make config（sample 副本）→ 填写凭据 → make up（一命令全自动）
# 配置唯一源：gateway.yaml（sample=最全配置项版本；正式版 gitignore 不入公开仓）
# make env：yaml-vars 同源渲染 .env（compose 消费；凭据零入库——.env gitignore）

SOLUTION      := gateway
SOL_DIR       := $(CURDIR)
CONFIG_YAML   ?= $(firstword $(wildcard $(SOL_DIR)/gateway.yaml) $(wildcard $(HOME)/.zeek/config/gateway.yaml) config-missing)
SAMPLE_YAML   := $(SOL_DIR)/gateway.sample.yaml
RUNTIME_DIR   := $(SOL_DIR)/runtime
COMPOSE       := docker compose -f $(SOL_DIR)/compose/docker-compose.yml
CERTGEN       := $(SOL_DIR)/../../docker/gateway/certgen.sh
VARS_SCRIPT   := $(SOL_DIR)/../../scripts/gw-yaml-to-vars.py

.PHONY: config certs env up reload down logs check next help

config:
	@if [ -f "$(CONFIG_YAML)" ]; then \
		echo "已存在: $(CONFIG_YAML)（手编后 make up 生效）"; \
	else \
		cp "$(SAMPLE_YAML)" "$(CONFIG_YAML)"; \
		echo "已生成: $(CONFIG_YAML)（按逐项注释填写后 make up）"; \
	fi

certs:
	@mkdir -p "$(RUNTIME_DIR)/certs"
	@if [ ! -s "$(RUNTIME_DIR)/certs/gateway.crt" ]; then \
		LAN_IP=$$(hostname -I | cut -d" " -f1); \
		ET_IP=$$(python3 -c "import yaml,re; c=(yaml.safe_load(open('$(CONFIG_YAML)')).get('components') or {}).get('easytier') or {}; src=c.get('config_file') or ''; ip='';\
			[ip := m.group(1) for l in open(src) for m in [re.match(r'^\s*ipv4\s*=\s*"(\d+(?:\.|\d+)*\d+)(?:/\\d+)?"', l)] if m] and ip or '10.126.126.10'" 2>/dev/null || echo "10.126.126.10"); \
		bash $(CERTGEN) "$(RUNTIME_DIR)/certs" gateway.gateway.lan "IP:$$LAN_IP" "IP:$$ET_IP"; \
	fi

env: certs
	@if [ ! -f "$(CONFIG_YAML)" ]; then \
		echo "❌ 未找到 gateway.yaml——请 make config 或显式指定 CONFIG_YAML=路径"; \
		exit 1; \
	fi
	@mkdir -p "$(RUNTIME_DIR)"
	@python3 $(VARS_SCRIPT) $(CONFIG_YAML) > $(RUNTIME_DIR)/gw-vars.env 2>/dev/null || true
	@python3 $(SOL_DIR)/services/env-render.py $(CONFIG_YAML) $(RUNTIME_DIR)/gw-vars.env $(SOL_DIR)/compose/.env
	@echo "[env] compose/.env 渲染完成（凭据零入库——凭据由编排运行时传导）"


up: certs env
	@set -eu; \
	set -a; . $(SOL_DIR)/compose/.env; set +a; \
	mkdir -p $(RUNTIME_DIR)/state/tailscale $(RUNTIME_DIR)/reports/vpn \
	         $(RUNTIME_DIR)/shared-conf $(RUNTIME_DIR)/certs-ts \
	         $(RUNTIME_DIR)/caddy $(RUNTIME_DIR)/homepage $(RUNTIME_DIR)/logs; \
	echo "[Stage1] 网络容器 gateway-net 起动——四门准备+连通探针"; \
	docker rm -f gateway-net 2>/dev/null || true; \
	$(COMPOSE) up -d gateway-net; \
	echo "[Stage1] done——状态表 runtime/reports/vpn/stage1-status.json"; \
	echo "[Stage2] 网关本体 gateway-app 起动——caddy 三门+发现器"; \
	$(COMPOSE) up -d gateway-app; \
	sleep 3; \
	echo "[Stage2] done"; \
	echo "── 终态清单 ──"; \
	python3 services/stage1-report.py $(RUNTIME_DIR)/reports/vpn/stage1-status.json 2>/dev/null \
		|| echo "  （状态表见 runtime/logs）"

# Stage2 最小实现：空 homepage 三门可访问（net 常驻持有网络状态；本体=caddy 单进程）
.PHONY: stage2
stage2: certs env
	@bash services/stage2-gateway.sh $(RUNTIME_DIR) $(CONFIG_YAML)

down:
	$(COMPOSE) down
	@rm -f $(RUNTIME_DIR)/state/stage1.done 2>/dev/null || true
	@echo "gateway 双容器与 stage1 状态已清（runtime/ 保留）"

logs:
	$(COMPOSE) logs -f --tail=100

check:
	@mkdir -p "$(RUNTIME_DIR)/logs"
	@bash "$(SOL_DIR)/services/check.sh" "$(RUNTIME_DIR)" | tee "$(RUNTIME_DIR)/logs/check-report.txt"

reload: up

help:
	@echo "make config     生成 gateway.yaml（sample 副本）"
	@echo "make certs      生成自签证书（多 SAN）"
	@echo "make env        渲染 compose/.env（yaml-vars 同源）"
	@echo "make up         一命令全自动（Stage1 网络→探针→Stage2 服务→终态清单）"
	@echo "make down       双容器停止+状态清"
	@echo "make logs       双容器日志"
	@echo "make check      部署后自检（容器/三门/证书/名录——报告落 runtime/logs）"
	@echo "make reload     凭据/配置改后热生效（=重新 make up 全链重建）"
