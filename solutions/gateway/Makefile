# Makefile —— gateway 一键启动（收敛：全部包装既有已验收机制，零新逻辑）
#
# 用法：cp gateway.sample.yaml gateway.yaml → 填写 → make up
# 配置唯一源：gateway/config.yaml（Makefile 不复制逻辑，变量缺省=探测+登记值）
#
# 前置：docker 已登录 ghcr；ai-infra-net 网络可自动创建

SOLUTION      := gateway
DEPLOY_ROOT   ?= $(CURDIR)/..
SOL_DIR       := $(DEPLOY_ROOT)/$(SOLUTION)
RENDER        := $(SOL_DIR)/render/Caddyfile
CERTS         := $(SOL_DIR)/certs
CONFIG_YAML   ?= $(CURDIR)/gateway.yaml

IMAGE         ?= ghcr.io/zeek-zhao/ai-infra/gateway:stable
PORT          ?= 8000
VPN_PORT      ?= 9999
SOCK_RO       ?= true
SELFCHECK_PORT?= 9998
SITE_DOMAIN   ?= ai-infra.lan
NETWORK       ?= ai-infra-net
GATEWAY_TAILSCALE ?= false
GATEWAY_EASYTIER  ?= false
GATEWAY_CLOUDFLARED?= false
GATEWAY_VPN   ?= none

.PHONY: up down logs certs check reload config help

help:
	@echo "gateway 一键启动目标集:"
	@echo "  make up      - deploy_suite_run 非交互部署（读 config.yaml 唯一源）"
	@echo "  make down    - 停止并移除 gateway 容器（卷保留）"
	@echo "  make logs    - gateway 容器日志"
	@echo "  make certs   - certgen 或核验已有证书"
	@echo "  make check   - preflight 预检"
	@echo "  make reload  - route-sync 触发重渲染+热加载"
	@echo "  make config  - 生成/显示 config.yaml"

# config.yaml 唯一源生成（存在则不覆盖——手编保护；删除后重跑本目标重新生成）
config:
	@if [ -f "$(CONFIG_YAML)" ]; then \
		echo "config.yaml 在位（手编保护，不覆盖）: $(CONFIG_YAML)"; \
	else \
		mkdir -p $(SOL_DIR); \
		printf '%s\n' \
			"SOLUTION: $(SOLUTION)" \
			"CONTAINER_NAME: $(SOLUTION)" \
			"IMAGE_REF: $(IMAGE)" \
			"PORT: $(PORT)" \
			"VPN_PORT: $(VPN_PORT)" \
			"PUBLISHED: true" \
			"PUID: $(shell id -u)" \
			"PGID: $(shell id -g)" \
			"SOCK_RO: $(SOCK_RO)" \
			"SELFCHECK_PORT: $(SELFCHECK_PORT)" \
			"SITE_DOMAIN: $(SITE_DOMAIN)" \
			"NETWORK: $(NETWORK)" \
			"GW_HTTPS_PORT: $(PORT)" \
			"HOST_PORT_HTTPS: $(PORT)" \
			"HOST_PORT_VPN: $(VPN_PORT)" \
			"GATEWAY_TAILSCALE: $(GATEWAY_TAILSCALE)" \
			"GATEWAY_EASYTIER: $(GATEWAY_EASYTIER)" \
			"GATEWAY_CLOUDFLARED: $(GATEWAY_CLOUDFLARED)" \
			"GATEWAY_VPN: $(GATEWAY_VPN)" \
			"CADDYFILE: /etc/caddy/Caddyfile" \
			"TLS_CERT: /etc/gateway/certs/gateway.crt" \
			"TLS_KEY: /etc/gateway/certs/gateway.key" > $(CONFIG_YAML); \
		echo "config.yaml 生成: $(CONFIG_YAML)"; \
	fi

certs:
	@mkdir -p $(CERTS)
	@bash $(CURDIR)/../../docker/gateway/certgen.sh $(CERTS) gateway.ai-infra.lan

check: certs $(CONFIG_YAML)
	@/bin/sh $(CURDIR)/../../common/deploy/cli.sh deploy_suite_run \
		--deploy-root $(DEPLOY_ROOT) \
		--solution $(SOLUTION) \
		--config $(CONFIG_YAML)

up: certs $(CONFIG_YAML)
	@mkdir -p $(SOL_DIR)
	@cp $(CONFIG_YAML) $(SOL_DIR)/config.yaml
	@/bin/sh $(CURDIR)/../../common/deploy/cli.sh deploy_suite_run \
		--deploy-root $(DEPLOY_ROOT) \
		--solution $(SOLUTION) \
		--config $(SOL_DIR)/config.yaml
	@echo "gateway 已部署（HTTPS:$(PORT)）"

down:
	docker rm -f gateway 2>/dev/null || true
	@echo "gateway 容器已移除（certs/render/config.yaml 保留）"

logs:
	docker logs -f gateway

reload:
	@/bin/sh $(CURDIR)/../../common/gateway/cli.sh gw_render_entries \
		--config $(SOL_DIR)/state/declaration.1.env \
		--out $(RENDER) \
		--certs $(CERTS)
	@docker exec gateway caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile
	@echo "gateway 重渲染+热加载完成"
