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
SEED_KEYS   := $(CURDIR)/deploy/seed-gateway-keys.py
SEED_PROVIDER := $(CURDIR)/deploy/seed-provider.py
CERTS_DIR   := $(CURDIR)/certs
ENV_FILE    ?= $(CURDIR)/.env
COMPOSE_DIR := $(CURDIR)/compose
PROVIDER_ID ?= ai-infra-backend
FORCE_RECREATE ?=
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
	@echo "  make down    - 移除容器和挂载卷（⚠ 销毁警示输出；数据不可恢复；重建=make up 声明式全量重播种）"
	@echo "  make logs    - compose logs -f magpie-gw"
	@echo "  make certs   - 生成自签证书占位（TLS 本轮不做——拍板 B 注记；机制后置）"
	@echo "  make check   - 预检+API 断言：compose config/镜像/网关就绪/经网关 chat completion content 非空"
	@echo "  make reload  - 凭证/配置改后热生效（=重新 make up 全链重建 --force-recreate+播种）"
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
	@if [ ! -f "$(CONFIG_YAML)" ]; then \
		cp $(SAMPLE_YAML) $(CONFIG_YAML) && chmod 600 $(CONFIG_YAML) && \
		echo "magpie-gw.yaml 缺席——已从 sample 引导生成（请按注释填写 backend_api 后重跑 make env）"; \
	fi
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
	eval "$$(python3 $(YAML_VARS) $(CONFIG_YAML))"; \
	export COMPOSE_PROJECT_NAME CONTAINER IMAGE RESTART_POLICY NETWORK MAGPIE_ADDR MAGPIE_DATA_VOLUME MAGPIE_WEB_ENABLE MAGPIE_PANEL_ADDR PORTS MAGPIE_WEB_KEY; \
	if ! docker manifest inspect "$$IMAGE" >/dev/null 2>&1; then \
		if [ -n "$${GH_TOKEN:-}" ]; then \
			echo "ghcr 登录尝试（GH_TOKEN）…"; \
			echo "$$GH_TOKEN" | docker login ghcr.io -u "$${GH_USER:-$$(id -un)}" --password-stdin >/dev/null 2>&1 || true; \
		fi; \
		if docker manifest inspect "$$IMAGE" >/dev/null 2>&1; then \
			echo "ghcr 登录完成——镜像已可拉取"; \
		else \
			echo "提示: 镜像需 ghcr 登录——docker login ghcr.io -u <用户> --password-stdin（read:packages token；或 export GH_TOKEN 后重试 make up）"; \
		fi; \
	fi; \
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
			for m in $$PORTS; do \
				case "$$m" in \
					*[!0-9]*) echo "      - \"$$m\"";; \
					*) echo "      - \"$$m:$$m\"";; \
				esac; \
			done; \
		fi; \
	} > "$$OVR"; \
	$(COMPOSE) -f "$$OVR" up -d $(FORCE_RECREATE); \
	i=1; \
	while [ $$i -le 30 ]; do \
		docker exec $(NAME) curl -sf http://127.0.0.1:3425/v1/models >/dev/null 2>&1 && break; \
		sleep 1; i=$$(( i + 1 )); \
	done; \
	if ! docker exec $(NAME) curl -sf http://127.0.0.1:3425/v1/models >/dev/null 2>&1; then \
		echo "网关未就绪（容器内 3425）"; docker logs --tail 20 $(NAME); exit 1; \
	fi
	@python3 deploy/seed-provider.py $(CONFIG_YAML) --name $(NAME) --provider-id $(PROVIDER_ID)
	@echo "provider 播种完成（操作→验证→重试；上游/凭据问题如实报红）"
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
	@echo "── 发布实态 ──"; \
	PUB=$$(docker port $(NAME) 2>/dev/null | tr '\n' ' '); \
	if [ -n "$$PUB" ]; then \
		echo "  已发布: $$PUB"; \
	else \
		echo "  零暴露（3425 API/3430 面板经 gateway 反代；对外启用=magpie-gw.yaml ports 取消注释后 make up）"; \
	fi; \
	echo "magpie-gw 已部署（容器 $(NAME)；宿主映射见 docker port $(NAME)，默认零暴露经 gateway 反代）"

reload: env
	@$(MAKE) --no-print-directory up FORCE_RECREATE=--force-recreate
	@echo "reload 完成：全链重建（--force-recreate+播种钩子；凭证/配置改后热生效口径=重新 make up）"
down:
	@VOL=$$(python3 $(YAML_VARS) $(CONFIG_YAML) | sed -n 's/^MAGPIE_DATA_VOLUME=//p'); \
	[ -n "$$VOL" ] || VOL=magpie-gw-config; \
	docker compose -f $(COMPOSE_DIR)/docker-compose.yml down; \
	echo "── ⚠ 销毁警示：删除数据卷 $$VOL（providers/keys/插件/usage 数据不可恢复；重建=make up 声明式全量重播种）──"; \
	docker volume rm "$$VOL" >/dev/null 2>&1 \
		|| { sleep 2; docker volume rm "$$VOL" >/dev/null 2>&1; } \
		|| true; \
	if docker volume inspect "$$VOL" >/dev/null 2>&1; then \
		echo "⚠ 卷 $$VOL 删除失败（容器占用或权限——按名过滤保留现场）"; \
	else \
		echo "卷 $$VOL 已清 ✓"; \
	fi; \
	echo "── 当前处于 down 态：网页/API 停服——恢复=make up（声明式全量重播种）──"

logs:
	@docker compose -f $(COMPOSE_DIR)/docker-compose.yml logs -f $(NAME)

check:
	@test -f "$(CONFIG_YAML)" || { echo "缺 $(CONFIG_YAML)（make config 生成）"; exit 1; }
	@python3 $(YAML_VARS) $(CONFIG_YAML) --env-file >/dev/null && \
		$(COMPOSE) config -q && echo "compose config ✓"
	@docker manifest inspect $$(grep -E '^IMAGE=' $(ENV_FILE) | cut -d= -f2-) >/dev/null 2>&1 && echo "镜像可达: $$(grep -E '^IMAGE=' $(ENV_FILE) | cut -d= -f2-)" || \
		docker manifest inspect ghcr.io/yetone/magpie:latest >/dev/null && echo "镜像可达: ghcr.io/yetone/magpie:latest（回退口径）"
	@python3 $(YAML_VARS) $(CONFIG_YAML) --check-ports --name $(NAME)
	@if docker ps --format '{{.Names}}' | grep -qx '$(NAME)'; then \
		docker exec $(NAME) curl -sf http://127.0.0.1:3425/v1/models >/dev/null && \
		echo "网关就绪: 容器内 3425（/v1/models 应答）"; \
		M=$$($(BACKEND_GET) model); \
		if [ -n "$$M" ]; then \
			R=""; A=1; \
			while [ $$A -le 3 ]; do \
				R=$$(docker exec $(NAME) curl -s --max-time 120 -X POST http://127.0.0.1:3425/v1/chat/completions -H 'Content-Type: application/json' -d "{\"model\":\"$$M\",\"messages\":[{\"role\":\"user\",\"content\":\"reply with the single word: pong\"}],\"max_tokens\":512}"); \
				if echo "$$R" | python3 -c 'import json,sys;d=json.load(sys.stdin);c=(d.get("choices") or [{}])[0].get("message",{}).get("content") or "";sys.exit(0 if len(c)>0 else 1)' 2>/dev/null; then break; fi; \
				A=$$(( A + 1 )); [ $$A -le 3 ] && sleep 5; \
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

