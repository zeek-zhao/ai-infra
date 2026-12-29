# Makefile —— mcp-gw 单端口 HTTPS v3（需求方 2026-12-28 确认：caddy 443 TLS 终止+
# services 矩阵路径路由+supergateway 实例×N 自动端口+supervisord 渲染编排）
#
# 完全自包含（round-11 承接）：直连 docker run+方案内渲染（render-stack.sh）+方案内
# TLS certgen（tls-certgen.sh）——零跨方案依赖。
# 用法：make config → 填 mcp-gw.yaml（services 矩阵每站多用户多凭证）→ make up
#       或外部凭证直读：make up CONFIG_YAML=/home/jenkins/.zeek/.secrets/mcp-gw.yaml
# 端口：ports 注释态=零暴露（默认）；取消注释（如 ["8888": 443]）=宿主 8888 → 容器
#   443 TLS 入口（验收手动打开；1:1 规则，禁回环前缀）。443 为镜像内置监听，无需配置。
# URL：https://<宿主IP>:<宿主口>/<station>/<user>/sse（自签信任前 curl -k）
# 验收：bats tests/mcp-gw.bats（18 用例：回归+HTTPS 路径路由逐站+多用户并存）

SOLUTION     := mcp-gw
SOL_DIR      := $(CURDIR)
CONFIG_YAML  ?= $(SOL_DIR)/mcp-gw.yaml
SAMPLE_YAML  := $(SOL_DIR)/mcp-gw.sample.yaml
OUTPUT_DIR   := $(SOL_DIR)/output
RENDER_DIR   := $(OUTPUT_DIR)/render
CERTS_DIR    := $(OUTPUT_DIR)/certs
RENDER       := $(SOL_DIR)/deploy/render-stack.sh
SERVICES_DIR := $(SOL_DIR)/services
TLS_CERTGEN  := $(SOL_DIR)/deploy/tls-certgen.sh
IMAGE_DFLT   := ghcr.io/zeek-zhao/ai-infra/mcp-gw:stable

.PHONY: up down logs check reload config certs render help

help:
	@echo "mcp-gw 单端口 HTTPS v3 目标集:"
	@echo "  make up      - 渲染（services 矩阵→supervisord+Caddyfile）+直连部署（caddy 443 TLS+路径路由+实例×N）"
	@echo "                 外部凭证直读: make up CONFIG_YAML=/home/jenkins/.zeek/.secrets/mcp-gw.yaml"
	@echo "  make check   - 预检（docker/yaml/渲染/ports 形态/证书）"
	@echo "  make reload  - 配置/凭证改后热生效（重渲染+容器重建）"
	@echo "  make logs    - 容器日志（caddy+四站实例）"
	@echo "  make down    - 移除容器（output/ 保留）"
	@echo "  make config  - 从 sample 生成 mcp-gw.yaml（已存在则不覆盖）"
	@echo "  make certs   - TLS 自签证书生成（output/certs/；make up 自动调用）"
	@echo "  make render  - 仅渲染（services 矩阵→output/render/）"
	@echo "  bats tests/mcp-gw.bats - 18 用例验收（回归+HTTPS 路径路由逐站+多用户并存）"

config:
	@if [ -f "$(CONFIG_YAML)" ]; then \
		echo "已存在: $(CONFIG_YAML)（手编后 make up 生效）"; \
	else \
		cp "$(SAMPLE_YAML)" "$(CONFIG_YAML)"; \
		echo "已生成: $(CONFIG_YAML)（按逐项注释填写后 make up）"; \
	fi

certs:
	@LAN_IP=$$(ip route get 1.1.1.1 2>/dev/null | grep -oE 'src [0-9.]+' | cut -d' ' -f2); \
	@HTTP_HP=$$(cat $(RENDER_DIR)/host-ports.txt 2>/dev/null | tr ' ' '\n' | grep ':80$$' | cut -d: -f1 | head -1); \
	if [ -n "$$HTTP_HP" ]; then \
		TAKEN=$$(docker ps --format '{{{{.Names}}}} {{{{.Ports}}}}' | grep -E ':$$HTTP_HP(->|-)' | grep -v mcp-gw || true); \
		[ -z "$$TAKEN" ] || { echo "[check] HTTP 口 $$HTTP_HP 已被其他容器占用: $$TAKEN——请改口（sample ports）"; exit 1; }; \
		echo "[check] HTTP 口 $$HTTP_HP 空闲 ✓"; \
	fi; \
	bash $(TLS_CERTGEN) $(CERTS_DIR) mcp-gw.ai-infra.lan "$${LAN_IP:+IP:$$LAN_IP}"
	@cp $(SERVICES_DIR)/gerrit-chain.pem $(CERTS_DIR)/gerrit-chain.pem
	@echo "[certs] gerrit TLS 链已同步 output/certs/（随 /etc/mcp-gw/tls ro 挂载进入容器）"

render:
	@python3 $(RENDER) $(CONFIG_YAML) $(RENDER_DIR)

up: render certs
	@set -eu; \
	docker image inspect "$${IMAGE:-$(IMAGE_DFLT)}" >/dev/null 2>&1 || docker pull "$${IMAGE:-$(IMAGE_DFLT)}" >/dev/null; \
	NETWORK="$${NETWORK:-ai-infra-net}"; \
	docker network inspect "$$NETWORK" >/dev/null 2>&1 || docker network create "$$NETWORK" >/dev/null; \
	PORTS="$$(cat $(RENDER_DIR)/host-ports.txt 2>/dev/null || true)"; \
	docker rm -f mcp-gw >/dev/null 2>&1 || true; \
	set --; \
	set -- "$$@" --name mcp-gw --hostname mcp-gw --network "$$NETWORK" --restart unless-stopped; \
	set -- "$$@" --sysctl net.ipv4.ip_unprivileged_port_start=0; \
	set -- "$$@" -v "$(RENDER_DIR):/etc/mcp-gw/render:ro" -v "$(CERTS_DIR):/etc/mcp-gw/tls:ro"; \
	set -- "$$@" -v "$(SERVICES_DIR)/entrypoint.sh:/usr/local/bin/entrypoint.sh:ro" -v "$(RENDER_DIR)/supervisord.conf:/etc/supervisor/conf.d-mcp/supervisord.conf:ro"; \
	for pair in $$PORTS; do set -- "$$@" -p "$$pair"; done; \
	set -- "$$@" -l "ai-infra.solution=mcp-gw" -l "ai-infra.service.name=mcp-gw"; \
	docker run -d "$$@" "$${IMAGE:-$(IMAGE_DFLT)}" >/dev/null; \
	HP="$$(echo $$PORTS | cut -d' ' -f1 | cut -d: -f1)"; \
	echo "[up] 镜像: $${IMAGE:-$(IMAGE_DFLT)}"; \
	[ -n "$$PORTS" ] && echo "[up] 端口映射(TLS 入口): $$PORTS（443=容器内 caddy）" || echo "[up] 端口: 零暴露（ports 注释态；同网容器名 https://mcp-gw:443 访问）"; \
	i=0; ok=0; \
	while [ $$i -lt 90 ]; do \
		docker exec mcp-gw curl -sk -o /dev/null --max-time 3 https://127.0.0.1:443/ 2>/dev/null && { ok=1; break; } || true; \
		i=$$((i + 1)); sleep 1; \
	done; \
	[ "$$ok" = "1" ] || { echo "ERROR: 90s caddy 未就绪（make logs 排查）"; docker logs --tail 50 mcp-gw || true; exit 1; }; \
	echo "[up] mcp-gw 就绪（caddy 443 TLS + supergateway 实例×N）"; \
	echo "[up] 接入 URL: https://<宿主IP>:$${HP:-8888}/<station>/<user>/sse（自签 curl -k；详见 USAGE §②）"; \
	echo "[up] 逐站测试: bats tests/mcp-gw.bats（18 用例）——分站可复制命令见 TESTING.md §4"

check:
	@set -eu; \
	echo "[check 1/6] docker daemon 可达"; \
	docker info --format '  ok: server {{index .ServerVersion}}' >/dev/null; \
	echo "[check 2/7] mcp-gw.yaml 存在"; \
	[ -f "$(CONFIG_YAML)" ] || { echo "  缺少 $(CONFIG_YAML)——make config 生成后填写"; exit 2; }; \
	echo "  ok: $(CONFIG_YAML)"; \
	echo "[check 3/7] services 矩阵渲染"; \
	python3 $(RENDER) $(CONFIG_YAML) $(OUTPUT_DIR)/render >/dev/null; \
	echo "  ok: $(RENDER_DIR)"; \
	echo "[check 4/7] ports 形态"; \
	for pair in $$(cat $(RENDER_DIR)/host-ports.txt 2>/dev/null || true); do \
		case "$$pair" in \
			*:*:*|*[!0-9]*:*) echo "  ERROR: ports 形态非法: $$pair（应为 host:container 数字对，1:1 禁回环前缀）"; exit 2 ;; \
			*:*) ;; \
			*) echo "  ERROR: ports 形态非法: $$pair"; exit 2 ;; \
		esac; \
	done; \
	echo "  ok: $$(cat $(RENDER_DIR)/host-ports.txt 2>/dev/null || echo 零暴露注释态)"; \
	echo "[check 5/7] TLS 证书"; \
	[ -s "$(CERTS_DIR)/mcp-gw.crt" ] || bash $(TLS_CERTGEN) $(CERTS_DIR) mcp-gw.ai-infra.lan >/dev/null; \
	openssl x509 -in "$(CERTS_DIR)/mcp-gw.crt" -noout -subject >/dev/null && echo "  ok: $(CERTS_DIR)/mcp-gw.crt"; \
	echo "[check 6/7] 运行态挂载文件权限一致（entrypoint 可执行/链与渲染可读）"; \
	test -r "$(SERVICES_DIR)/entrypoint.sh" && test -x "$(SERVICES_DIR)/entrypoint.sh" && echo "  ok: entrypoint.sh r+x"; \
	test -r "$(SERVICES_DIR)/gerrit-chain.pem" && echo "  ok: gerrit-chain.pem r"; \
	test -r "$(RENDER_DIR)/supervisord.conf" && echo "  ok: 渲染 conf r"; \
	echo "[check 7/7] network: $${NETWORK:-ai-infra-net}"; \
	docker network inspect "$${NETWORK:-ai-infra-net}" >/dev/null 2>&1 && echo "  ok: 已存在" || echo "  （不存在——make up 自动创建）"; \
	echo "[check] 全部通过"

reload:
	@echo "[reload] 重渲染+重建容器（配置/凭证立即生效）"
	@$(MAKE) --no-print-directory up

down:
	@docker rm -f mcp-gw 2>/dev/null && echo "[down] mcp-gw 容器已移除（按名过滤；output/ 保留）" || echo "[down] 容器不存在"

logs:
	@exec docker logs -f mcp-gw
