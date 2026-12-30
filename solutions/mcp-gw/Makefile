# Makefile —— mcp-gw 单端口 HTTP（round-36 compose 唯一部署形态；round-22 HTTPS 移除）
# 部署=compose 唯一（docker run 直连退役）；配置唯一源=mcp-gw.yaml（yaml-vars 同源渲染）。
# 用法：make env → make config（或手编 mcp-gw.yaml）→ make up（render certs→compose up -d）

SOLUTION     := mcp-gw
SOL_DIR      := $(CURDIR)
CONFIG_YAML  ?= $(SOL_DIR)/mcp-gw.yaml
SAMPLE_YAML  := $(SOL_DIR)/mcp-gw.sample.yaml
OUTPUT_DIR   := $(SOL_DIR)/output
RENDER_DIR   := $(OUTPUT_DIR)/render
CERTS_DIR    := $(OUTPUT_DIR)/certs
RENDER       := $(SOL_DIR)/deploy/render-stack.sh
YAML_VARS    := $(SOL_DIR)/deploy/yaml-vars.sh
SERVICES_DIR := $(SOL_DIR)/services
COMPOSE_DIR  := $(SOL_DIR)/compose
IMAGE_DFLT   := ghcr.io/rollingwireless/ai-infra/mcp-gw:stable

.PHONY: help config env certs render up down logs check reload

help:
	@echo "mcp-gw compose 部署目标集（HTTP-only）："
	@echo "  make env     - yaml-vars 同源渲染 compose .env（0600 不入库——配置唯一源）"
	@echo "  make config  - 从 sample 生成 mcp-gw.yaml（已存在则不覆盖）"
	@echo "  make certs   - gerrit 出站 CA 链同步（output/certs/；make up 自动调用）"
	@echo "  make render  - services 矩阵渲染（supervisord+Caddyfile+mcp-config）"
	@echo "  make up      - render certs env → docker compose up -d（唯一部署形态）"
	@echo "  make check   - 预检（docker/yaml/渲染/ports/死映射/占用检测）"
	@echo "  make reload  - 配置/凭证改后热生效（重渲染+compose 重建）"
	@echo "  make down    - docker compose down（output/ 保留）"
	@echo "  make logs    - compose logs -f"

config:
	@if [ -f "$(CONFIG_YAML)" ]; then \
		echo "已存在: $(CONFIG_YAML)（手编后 make up 生效）"; \
	else \
		cp "$(SAMPLE_YAML)" "$(CONFIG_YAML)"; \
		echo "已生成: $(CONFIG_YAML)（按逐项注释填写后 make up）"; \
	fi

env:
	@mkdir -p $(COMPOSE_DIR)
	@sh $(YAML_VARS) $(CONFIG_YAML) > $(COMPOSE_DIR)/.env.raw
	@grep -E '^(IMAGE|NETWORK|PORTS|PUID|PGID)=' $(COMPOSE_DIR)/.env.raw > $(COMPOSE_DIR)/.env
	HTTP_HP=$$(grep -E ":80$$" $(RENDER_DIR)/host-ports.txt 2>/dev/null | head -1 | cut -d: -f1); \
	[ -n "$$HTTP_HP" ] && echo "HTTP_HOST_PORT=$$HTTP_HP" >> $(COMPOSE_DIR)/.env && echo "[env] HTTP_HOST_PORT=$$HTTP_HP（:80 映射派生——单源零硬编码）"; \
	[ -n "$$HTTP_HP" ] && echo "HTTP_HOST_PORT=$$HTTP_HP" >> $(COMPOSE_DIR)/.env && echo "[env] HTTP_HOST_PORT=$$HTTP_HP（PORTS :80 映射派生——单源）"; \
	true
	@if grep -q '^PUID=.*auto' $(COMPOSE_DIR)/.env; then \
		sed -i "s/^PUID=.*/PUID=$$(id -u)/;s/^PGID=.*/PGID=$$(id -g)/" $(COMPOSE_DIR)/.env; \
		echo "[env] PUID/PGID auto→数值解析: $$(id -u)/$$(id -g)"; \
	fi
	@chmod 0600 $(COMPOSE_DIR)/.env
	@rm -f $(COMPOSE_DIR)/.env.raw
	@echo "[env] compose .env 渲染完成（0600 不入库）：$(COMPOSE_DIR)/.env"

certs:
	@mkdir -p $(CERTS_DIR)
	@if [ -f $(SERVICES_DIR)/gerrit-chain.pem ]; then cp $(SERVICES_DIR)/gerrit-chain.pem $(CERTS_DIR)/gerrit-chain.pem; echo "[certs] gerrit 出站 CA 链已同步"; else echo "[certs] 链源已退役（TOFU 运行时拉取——entrypoint 启动自动重拉）"; fi

render:
	@python3 $(RENDER) $(CONFIG_YAML) $(RENDER_DIR)

up: render certs env
	@set -eu; \
	docker compose -f $(COMPOSE_DIR)/docker-compose.yml --env-file $(COMPOSE_DIR)/.env up -d; \
	sleep 5; \
	docker exec mcp-gw curl -s -o /dev/null --max-time 3 http://127.0.0.1:80/ 2>/dev/null && echo "[up] mcp-gw 就绪（caddy :80 HTTP+supergateway 实例×N）" || echo "[up] 启动中（curl http://127.0.0.1:80 稍后复测）"; \
	echo "[up] 接入 URL: http://<LAN-IP>:8888/<station>/<user>/mcp（mcp-config.json 已渲染）"

check:
	@set -eu; \
	echo "[check 1/6] docker/compose 可达"; \
	docker info --format '  ok: server' >/dev/null; \
	docker compose version >/dev/null; \
	echo "[check 2/7] mcp-gw.yaml 存在"; \
	test -f "$(CONFIG_YAML)"; \
	echo "[check 3/7] services 矩阵渲染"; \
	python3 $(RENDER) $(CONFIG_YAML) $(RENDER_DIR) >/dev/null; \
	echo "  ok: $(RENDER_DIR)"; \
	echo "[check 4/7] ports 形态"; \
	for pair in $$(cat $(RENDER_DIR)/host-ports.txt 2>/dev/null || true); do \
		case "$$pair" in *:*) ;; *) echo "  ERROR: ports 形态非法: $$pair"; exit 2 ;; esac; \
	done; \
	echo "  ok: $$PORTS"; \
	echo "[check 5/7] gerrit 出站 CA 链"; \
	test -s "$(CERTS_DIR)/gerrit-chain.pem" && echo "  ok: 在位"; \
	echo "[check 6/7] HTTP 口占用检测"; \
	HTTP_HP=$$(cat $(RENDER_DIR)/host-ports.txt 2>/dev/null | tr ' ' '\n' | grep ':80$$' | cut -d: -f1 | head -1); \
	if [ -n "$$HTTP_HP" ]; then \
		TAKEN=$$(docker ps --format '{{{{.Names}}}} {{{{.Ports}}}}' | grep -E ':$$HTTP_HP(->|-)' | grep -v mcp-gw || true); \
		[ -z "$$TAKEN" ] || { echo "  ⚠ HTTP 口 $$HTTP_HP 已被其他容器占用: $$TAKEN——请改口"; exit 2; }; \
		echo "  ok: $$HTTP_HP 空闲"; \
	fi; \
	echo "[check] 全部通过"

reload: render certs env
	@set -eu; \
	docker compose -f $(COMPOSE_DIR)/docker-compose.yml --env-file $(COMPOSE_DIR)/.env up -d --force-recreate; \
	echo "[reload] 重渲染+容器重建完成"

down:
	@docker compose -f $(COMPOSE_DIR)/docker-compose.yml down || true
	@echo "[down] mcp-gw 已停止（output/ 保留）"

logs:
	@docker compose -f $(COMPOSE_DIR)/docker-compose.yml logs -f
