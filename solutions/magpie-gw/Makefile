# Makefile —— magpie-gw 一键启动（compose 薄层；需求方 2026-12-30 拍板实施）
#
# 配置唯一源：magpie-gw.yaml（sample=最全配置项版本；正式版 gitignore 0600 不入公开仓）
# 部署形态：make env（yaml-vars 同源渲染 .env 0600）→ make up（docker compose up + 播种钩子）
# 值零硬编码：IMAGE/ports/BACKEND_API/GATEWAY_KEYS/WEB_KEY 全部经 deploy/yaml-vars 从 YAML 读取
# key 纪律：backend_api.api_key/gateway_keys 值经 stdin 进容器（argv 无明文），配置文件 gitignore
# 镜像策略（D23）：只从 ghcr 拉取（CI 构建），禁止本地编译——自建 stable 三 tag 由 CI 产出
# CI 域（不在本 Makefile）：构建=build.yml / 每日检测=magpie-upstream-detect.yml / 清除=prune.yml
#   （交互形态：gh workflow run <workflow> --ref main；help 底部注记）
# TLS：本轮不做（需求方拍板 B 注记留档——certs 目标保留占位，tls.enabled 机制后置）

SOLUTION    := magpie-gw
NAME        ?= magpie-gw
CONFIG_YAML ?= $(CURDIR)/magpie-gw.yaml
SAMPLE_YAML := $(CURDIR)/magpie-gw.sample.yaml
YAML_VARS   := $(CURDIR)/deploy/yaml-vars
SEED_KEYS   := $(CURDIR)/seed-gateway-keys.py
CERTS_DIR   := $(CURDIR)/certs
ENV_FILE    ?= $(CURDIR)/.env
COMPOSE_DIR := $(CURDIR)/compose
PROVIDER_ID ?= ai-infra-backend
COMPOSE     := docker compose -f $(COMPOSE_DIR)/docker-compose.yml --env-file $(ENV_FILE)

# backend_api 子键读取（api_key 只进 shell 变量/stdin，不回显）
BACKEND_GET = python3 -c 'import yaml,sys;d=yaml.safe_load(open(sys.argv[1]));b=d.get("backend_api") or {};print(b.get(sys.argv[2],"") or "")' $(CONFIG_YAML)
GATEWAY_GET = python3 -c 'import yaml,sys;d=yaml.safe_load(open(sys.argv[1]));ks=d.get("gateway_keys") or [];print((ks[0].get(sys.argv[2]) or "") if ks else "")' $(CONFIG_YAML)

.PHONY: help config env up down logs certs check reload

help:
	@echo "magpie-gw 一键启动（compose 薄层；自建 stable 三 tag / 官方 latest 回退）:"
	@echo "  make config  - 从 sample 生成 magpie-gw.yaml 初稿（0600 gitignore；已存在不覆盖）"
	@echo "  make env     - yaml-vars 同源渲染 .env（0600；gateway_keys 留空先自动生成写回）"
	@echo "  make up      - 部署（compose up + provider/gateway_keys 播种钩子 + 网页地址/API curl 输出）"
	@echo "  make down    - compose down（卷 $(shell python3 -c 'import yaml;print(yaml.safe_load(open("magpie-gw.sample.yaml")).get("volume","magpie-gw-config"))' 2>/dev/null || echo magpie-gw-config) 保留）"
	@echo "  make logs    - compose logs -f magpie-gw"
	@echo "  make certs   - 生成自签证书占位（TLS 本轮不做——拍板 B 注记；机制后置）"
	@echo "  make check   - 预检+API 断言：compose config/镜像/网关就绪/经网关 chat completion content 非空"
	@echo "  make reload  - 重注册 provider+gateway_keys（不重建容器；端口/镜像变更须 make up）"
	@echo ""
	@echo "测试: bats tests/magpie-gw.bats 七用例（先 make up；说明见 README.md）"
	@echo "CI 域: 构建=gh workflow run build.yml --ref main ｜ 每日检测=magpie-upstream-detect.yml ｜ 清除=prune.yml"

config:
	@if [ -f "$(CONFIG_YAML)" ]; then \
		echo "已存在 $(CONFIG_YAML)（手编后 make env && make up 生效）"; \
	else \
		cp $(SAMPLE_YAML) $(CONFIG_YAML) && chmod 600 $(CONFIG_YAML) && \
		echo "已生成 $(CONFIG_YAML)：填写 backend_api 三项（零入库）后 make env && make up"; \
	fi

env:
	@OUT=$$(python3 $(SEED_KEYS) --ensure-key0 $(CONFIG_YAML)); \
	case "$$OUT" in GENERATED*) echo "gateway_keys[0].key 留空——已自动生成并写回 magpie-gw.yaml（请自行抄存）: $${OUT#GENERATED }";; esac
	@python3 $(YAML_VARS) $(CONFIG_YAML) --env-file && chmod 600 $(ENV_FILE) && \
		echo "已渲染 $(ENV_FILE)（0600 gitignore；compose --env-file 消费）"

certs:
	@mkdir -p $(CERTS_DIR)
	@if [ ! -s $(CERTS_DIR)/magpie-gw.crt ]; then \
		openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
			-keyout $(CERTS_DIR)/magpie-gw.key -out $(CERTS_DIR)/magpie-gw.crt \
			-days 825 -nodes -subj "/CN=magpie-gw.lan" >/dev/null 2>&1 && \
		chmod 600 $(CERTS_DIR)/magpie-gw.key; \
	fi
	@echo "证书就绪: $(CERTS_DIR)/magpie-gw.{crt,key}（TLS 接线本轮不做——拍板 B 注记；机制后置）"

up: env
	@set -eu; \
	set -a; . $(ENV_FILE); set +a; \
	docker network inspect "$$NETWORK" >/dev/null 2>&1 || docker network create "$$NETWORK" >/dev/null; \
	OVR="$(COMPOSE_DIR)/docker-compose.ports.yml"; \
	rm -f "$$OVR"; \
	{ \
		echo "services:"; \
		echo "  $(NAME):"; \
		if [ "$$MAGPIE_WEB_ENABLE" = "true" ]; then \
			PADDR=$${MAGPIE_PANEL_ADDR:-0.0.0.0:3430}; \
			echo "    command: [\"web\", \"--addr\", \"$$PADDR\", \"--no-open\"]"; \
		fi; \
		if [ -n "$$PORTS" ]; then \
			echo "    ports:"; \
			for m in $$PORTS; do echo "      - \"$$m\""; done; \
		fi; \
	} > "$$OVR"; \
	$(COMPOSE) -f "$$OVR" up -d; \
	i=1; \
	while [ $$i -le 30 ]; do \
		docker exec $(NAME) curl -sf http://127.0.0.1:3425/v1/models >/dev/null 2>&1 && break; \
		sleep 1; i=$$(( i + 1 )); \
	done; \
	if ! docker exec $(NAME) curl -sf http://127.0.0.1:3425/v1/models >/dev/null 2>&1; then \
		echo "网关未就绪（容器内 3425）"; docker logs --tail 20 $(NAME); exit 1; \
	fi
	@if [ "$$($(BACKEND_GET) endpoint)" != "" ] && [ "$$($(BACKEND_GET) model)" != "" ]; then \
		E=$$($(BACKEND_GET) endpoint); M=$$($(BACKEND_GET) model); K=$$($(BACKEND_GET) api_key); \
		E=$${E%/chat/completions}; \
		docker exec $(NAME) magpie provider rm $(PROVIDER_ID) >/dev/null 2>&1 || true; \
		docker exec -i -e MG_URL="$$E" -e MG_MODEL="$$M" $(NAME) \
			sh -c 'exec magpie provider add $(PROVIDER_ID) url="$$MG_URL" key=- models="$$MG_MODEL"' >/dev/null && \
		printf '%s' "$$K" | docker exec -i $(NAME) magpie provider key $(PROVIDER_ID) - >/dev/null || { \
			echo "provider 注册失败: 检查 backend_api endpoint/key"; exit 1; }; \
		echo "provider 已注册: $(PROVIDER_ID) → backend（模型经网关 /v1 可用）"; \
	else \
		echo "backend_api 未配全——裸网关启动（/v1/models 为空目录；测试用例②自配临时 provider）"; \
	fi
	@python3 $(SEED_KEYS) $(CONFIG_YAML) --name $(NAME)
	@HOST_IP=$$(hostname -I 2>/dev/null | awk '{print $$1}'); \
	API_HP=$$(grep -E '^MAGPIE_API_PORT=' $(ENV_FILE) | cut -d= -f2); \
	PANEL_HP=$$(grep -E '^MAGPIE_PANEL_PORT=' $(ENV_FILE) | cut -d= -f2); \
	GKEY=$$($(GATEWAY_GET) key); \
	MODEL=$$($(BACKEND_GET) model); \
	echo "── 网页访问（web 模式）──"; \
	if [ -n "$$GKEY" ]; then \
		echo "  http://$${HOST_IP:-127.0.0.1}:$${PANEL_HP}/?k=$$GKEY"; \
	else \
		echo "  http://$${HOST_IP:-127.0.0.1}:$${PANEL_HP}/  （gateway_keys 未声明——key 见启动日志链接）"; \
	fi; \
	echo "  （地址在 ports 映射生效后可达；当前零暴露时经 gateway 反代，或启用 sample 端口预设）"; \
	if [ -n "$$MODEL" ]; then \
		echo "── API 测试（可直接复制执行）──"; \
		echo "  curl -X POST http://$${HOST_IP:-127.0.0.1}:$${API_HP}/v1/chat/completions -H 'Authorization: Bearer $$GKEY' -H 'Content-Type: application/json' -d '{\"model\":\"$$MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"reply with the single word: pong\"}],\"max_tokens\":512}'"; \
	else \
		echo "── API ── backend_api 未配全，路由暂不可用（填写后 make reload）──"; \
	fi
	@echo "magpie-gw 已部署（容器 $(NAME)；宿主映射见 docker port $(NAME)，默认零暴露经 gateway 反代）"

down:
	@set -a; [ -f "$(ENV_FILE)" ] && . ./$(notdir $(ENV_FILE)); set +a; \
	$(COMPOSE) down
	@echo "magpie-gw 容器已移除（数据卷保留——providers/keys/plugins 随卷持久；重建=再次 make up）"

logs:
	@docker compose -f $(COMPOSE_DIR)/docker-compose.yml logs -f $(NAME)

check:
	@test -f "$(CONFIG_YAML)" || { echo "缺 $(CONFIG_YAML)（make config 生成）"; exit 1; }
	@python3 $(YAML_VARS) $(CONFIG_YAML) --env-file >/dev/null && \
		$(COMPOSE) config -q && echo "compose config ✓"
	@docker manifest inspect $$(grep -E '^IMAGE=' $(ENV_FILE) | cut -d= -f2-) >/dev/null 2>&1 && echo "镜像可达: $$(grep -E '^IMAGE=' $(ENV_FILE) | cut -d= -f2-)" || \
		docker manifest inspect ghcr.io/yetone/magpie:latest >/dev/null && echo "镜像可达: ghcr.io/yetone/magpie:latest（回退口径）"
	@if docker ps --format '{{.Names}}' | grep -qx '$(NAME)'; then \
		docker exec $(NAME) curl -sf http://127.0.0.1:3425/v1/models >/dev/null && \
		echo "网关就绪: 容器内 3425（/v1/models 应答）"; \
		M=$$($(BACKEND_GET) model); \
		if [ -n "$$M" ]; then \
			R=""; A=1; \
			while [ $$A -le 2 ]; do \
				R=$$(docker exec $(NAME) curl -s --max-time 120 -X POST http://127.0.0.1:3425/v1/chat/completions -H 'Content-Type: application/json' -d "{\"model\":\"$$M\",\"messages\":[{\"role\":\"user\",\"content\":\"reply with the single word: pong\"}],\"max_tokens\":512}"); \
				if echo "$$R" | python3 -c 'import json,sys;d=json.load(sys.stdin);c=(d.get("choices") or [{}])[0].get("message",{}).get("content") or "";sys.exit(0 if len(c)>0 else 1)' 2>/dev/null; then break; fi; \
				A=$$(( A + 1 )); [ $$A -le 2 ] && sleep 3; \
			done; \
			if echo "$$R" | python3 -c 'import json,sys;d=json.load(sys.stdin);c=(d.get("choices") or [{}])[0].get("message",{}).get("content") or "";sys.exit(0 if len(c)>0 else 1)' 2>/dev/null; then \
				echo "API 断言: 经网关 chat completion content 非空 ✓"; \
			else \
				echo "API 断言失败: $$(printf '%s' "$$R" | head -c 200)"; exit 1; \
			fi; \
		else \
			echo "API 断言: backend_api 未配全——跳过（裸网关无路由）"; \
		fi; \
	else \
		echo "容器未运行（make up 启动）"; \
	fi

reload:
	@test -f "$(CONFIG_YAML)" || { echo "缺 $(CONFIG_YAML)"; exit 1; }
	@docker ps --format '{{.Names}}' | grep -qx '$(NAME)' || { echo "容器未运行：先 make up"; exit 1; }
	@docker exec $(NAME) magpie provider rm $(PROVIDER_ID) >/dev/null 2>&1 || true
	@if [ "$$($(BACKEND_GET) endpoint)" != "" ] && [ "$$($(BACKEND_GET) model)" != "" ]; then \
		E=$$($(BACKEND_GET) endpoint); M=$$($(BACKEND_GET) model); K=$$($(BACKEND_GET) api_key); \
		E=$${E%/chat/completions}; \
		docker exec -i -e MG_URL="$$E" -e MG_MODEL="$$M" $(NAME) \
			sh -c 'exec magpie provider add $(PROVIDER_ID) url="$$MG_URL" key=- models="$$MG_MODEL"' >/dev/null && \
		printf '%s' "$$K" | docker exec -i $(NAME) magpie provider key $(PROVIDER_ID) - >/dev/null && \
		docker exec $(NAME) magpie provider refresh $(PROVIDER_ID) >/dev/null 2>&1 || { \
			echo "provider 注册失败: 检查 backend_api endpoint/key"; exit 1; }; \
		echo "reload 完成: provider $(PROVIDER_ID) 已重注册（端口/镜像变更须 make up 重建）"; \
	else \
		echo "backend_api 未配全——reload 仅清除既有 provider（配置后重跑生效）"; \
	fi
	@python3 $(SEED_KEYS) $(CONFIG_YAML) --name $(NAME)
