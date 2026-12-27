# Makefile —— magpie-gw 一键启动（官方镜像直跑；自建链保留暂缓不删）
#
# 用法：make config → 填写 magpie-gw.yaml（backend_api 真实值零入库）→ make up
# 镜像：官方最新稳定版（ghcr.io/yetone/magpie:latest 跟随 GitHub release latest；口径见 magpie-gw.sample.yaml 头注）
# 官方镜像契约：/config 命名卷（nonroot uid 65532）；3425 网关 / 3430 面板（容器内监听）；
#              默认零宿主端口（D29，出口统一走 gateway 反代）；Debian 13 容器内可装软件。
# 凭据红线：backend_api.api_key 经 stdin 进容器（argv 无明文），配置文件 gitignore。

SOLUTION    := magpie-gw
NAME        ?= magpie-gw
CONFIG_YAML ?= $(CURDIR)/magpie-gw.yaml
SAMPLE_YAML := $(CURDIR)/magpie-gw.sample.yaml
DEPLOY_ARGS := $(CURDIR)/deploy-args.py
CERTS_DIR   := $(CURDIR)/certs
IMAGE       ?= ghcr.io/yetone/magpie:latest
NETWORK     ?= ai-infra-net
VOLUME      ?= magpie-gw-config
GW_PORT     ?= 3425
PROVIDER_ID ?= ai-infra-backend
SEED_KEYS   := $(CURDIR)/seed-gateway-keys.py

# backend_api 子键读取（api_key 只进 shell 变量/stdin，不回显）
BACKEND_GET = python3 -c 'import yaml,sys;d=yaml.safe_load(open(sys.argv[1]));b=d.get("backend_api") or {};print(b.get(sys.argv[2],"") or "")' $(CONFIG_YAML)

.PHONY: help config up down logs certs check reload

help:
	@echo "magpie-gw —— 官方镜像直跑方案（ghcr.io/yetone/magpie:latest，跟随官方最新稳定版；不自建）"
	@echo ""
	@echo "快速开始: make config → 编辑 magpie-gw.yaml 填 backend_api → make up → make check"
	@echo ""
	@echo "make config   生成部署态配置初稿（=样例副本 magpie-gw.yaml，0600，gitignore 不入库；含 backend_api/gateway_keys 占位）"
	@echo "              用法: make config ｜ 幂等：已存在不覆盖，重复执行安全"
	@echo "make up       部署/重建容器（读 magpie-gw.yaml 唯一源；backend_api 全填时自动注册 provider，key 走 stdin 零回显；gateway_keys 声明幂等注册+输出网页地址/API 测试 curl）"
	@echo "              用法: make up ｜ 幂等：先移除旧容器再建（数据卷保留）；provider 播种先 rm 再 add"
	@echo "              典型输出: 「magpie-gw 已部署（容器 magpie-gw；宿主映射见 docker port magpie-gw…）」"
	@echo "make down     停止并移除容器（数据卷 $(VOLUME) 与网络 $(NETWORK) 保留——数据不丢，重建=再次 make up）"
	@echo "              用法: make down"
	@echo "make logs     跟随容器日志（Ctrl-C 退出，不影响容器运行）"
	@echo "              用法: make logs"
	@echo "make certs    生成自签证书到 certs/（仅 tls.enabled: true 时需要；make up 会自动挂载）"
	@echo "              用法: make certs ｜ 典型输出: 「证书就绪: …/certs/magpie-gw.{crt,key}…」"
	@echo "make check    只读预检+API 断言：配置结构/镜像可达/网关就绪/经网关 chat completion content 非空（唯一写操作=一次生成调用）"
	@echo "              用法: make check ｜ 典型输出: 「预检通过: …（ports=N 映射, backend_api=…）」+「网关就绪」"
	@echo "make reload   热更新 backend_api provider（改配置后不重建容器；端口/镜像/TLS 变更须 make up 重建）"
	@echo "              用法: make reload ｜ 典型输出: 「reload 完成: provider ai-infra-backend 已重注册…」"
	@echo ""
	@echo "测试: bats tests/magpie-gw.bats 六用例（先 make up；说明见 README.md）"

config:
	@if [ -f "$(CONFIG_YAML)" ]; then \
		echo "已存在 $(CONFIG_YAML)（手编后 make up 生效）"; \
	else \
		cp $(SAMPLE_YAML) $(CONFIG_YAML) && chmod 600 $(CONFIG_YAML) && \
		echo "已生成 $(CONFIG_YAML)：填写 backend_api 三项（零入库）后 make up"; \
	fi

certs:
	@mkdir -p $(CERTS_DIR)
	@if [ ! -s $(CERTS_DIR)/magpie-gw.crt ]; then \
		openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
			-keyout $(CERTS_DIR)/magpie-gw.key -out $(CERTS_DIR)/magpie-gw.crt \
			-days 825 -nodes -subj "/CN=magpie-gw.lan" >/dev/null 2>&1 && \
		chmod 600 $(CERTS_DIR)/magpie-gw.key; \
	fi
	@echo "证书就绪: $(CERTS_DIR)/magpie-gw.{crt,key}（tls.enabled=true 时 up 自动挂载）"

up:
	@test -f "$(CONFIG_YAML)" || { echo "缺 $(CONFIG_YAML)：先 make config 并填写 backend_api（零入库）"; exit 1; }
	@GENOUT=$$(python3 $(DEPLOY_ARGS) --ensure-key0 $(CONFIG_YAML)); \
	case "$$GENOUT" in GENERATED*) echo "gateway_keys[0].key 留空——已自动生成并写回 magpie-gw.yaml（请自行抄存）: $${GENOUT#GENERATED }";; esac
	@docker network inspect $(NETWORK) >/dev/null 2>&1 || docker network create $(NETWORK)
	@docker rm -f $(NAME) >/dev/null 2>&1 || true
	@docker run -d --name $(NAME) $$($(DEPLOY_ARGS) $(CONFIG_YAML) --image $(IMAGE) --volume $(VOLUME) --network $(NETWORK) --certs $(CERTS_DIR))
	@rm -f $(CURDIR)/.magpie-gw.env
	@i=1; \
	while [ $$i -le 30 ]; do \
		docker exec $(NAME) curl -sf http://127.0.0.1:$(GW_PORT)/v1/models >/dev/null 2>&1 && break; \
		sleep 1; i=$$(( i + 1 )); \
	done; \
	if ! docker exec $(NAME) curl -sf http://127.0.0.1:$(GW_PORT)/v1/models >/dev/null 2>&1; then \
		echo "网关未就绪（容器内 $(GW_PORT)）"; docker logs --tail 20 $(NAME); exit 1; \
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
	WEB_HP=$$(python3 $(DEPLOY_ARGS) --host-port $(CONFIG_YAML) 3430); \
	API_HP=$$(python3 $(DEPLOY_ARGS) --host-port $(CONFIG_YAML) 3425); \
	GKEY=$$(python3 -c 'import yaml;ks=(yaml.safe_load(open("$(CONFIG_YAML)")) or {}).get("gateway_keys") or [];print((ks[0].get("key") or "").strip())'); \
	MODEL=$$($(BACKEND_GET) model); \
	echo "── 网页访问（web 模式）──"; \
	if [ -n "$$GKEY" ]; then \
		echo "  http://$${HOST_IP:-127.0.0.1}:$$WEB_HP/?k=$$GKEY"; \
	else \
		echo "  http://$${HOST_IP:-127.0.0.1}:$$WEB_HP/  （gateway_keys 未声明——key 见启动日志链接）"; \
	fi; \
	echo "  （地址在 ports 映射生效后可达；当前零暴露时经 gateway 反代，或取消 sample 端口预设注释）"; \
	if [ -n "$$MODEL" ]; then \
		echo "── API 测试（可直接复制执行）──"; \
		echo "  curl -X POST http://$${HOST_IP:-127.0.0.1}:$$API_HP/v1/chat/completions -H 'Authorization: Bearer $$GKEY' -H 'Content-Type: application/json' -d '{\"model\":\"$$MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"reply with the single word: pong\"}],\"max_tokens\":512}'"; \
	else \
		echo "── API ── backend_api 未配全，路由暂不可用（填写后 make reload）──"; \
	fi
	@echo "magpie-gw 已部署（容器 $(NAME)；宿主映射见 docker port $(NAME)，默认零暴露经 gateway 反代）"

down:
	@docker rm -f $(NAME) >/dev/null 2>&1 || true
	@echo "magpie-gw 容器已移除（卷 $(VOLUME) 与网络 $(NETWORK) 保留；清理卷须按名过滤: docker volume rm $(VOLUME)）"

logs:
	@docker logs -f $(NAME)

check:
	@test -f "$(CONFIG_YAML)" || { echo "缺 $(CONFIG_YAML)（make config 生成）"; exit 1; }
	@python3 $(DEPLOY_ARGS) --check $(CONFIG_YAML) --image $(IMAGE) --certs $(CERTS_DIR)
	@docker manifest inspect $(IMAGE) >/dev/null && echo "镜像可达: $(IMAGE)"
	@if docker ps --format '{{.Names}}' | grep -qx '$(NAME)'; then \
		docker exec $(NAME) curl -sf http://127.0.0.1:$(GW_PORT)/v1/models >/dev/null && \
		echo "网关就绪: 容器内 $(GW_PORT)（/v1/models 应答）"; \
		M=$$($(BACKEND_GET) model); \
		if [ -n "$$M" ]; then \
			R=""; A=1; \
			while [ $$A -le 2 ]; do \
				R=$$(docker exec $(NAME) curl -s --max-time 120 -X POST http://127.0.0.1:$(GW_PORT)/v1/chat/completions -H 'Content-Type: application/json' -d "{\"model\":\"$$M\",\"messages\":[{\"role\":\"user\",\"content\":\"reply with the single word: pong\"}],\"max_tokens\":512}"); \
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
		printf '%s' "$$K" | docker exec -i $(NAME) magpie provider key $(PROVIDER_ID) - >/dev/null || { \
			echo "provider 注册失败: 检查 backend_api endpoint/key"; exit 1; }; \
		docker exec $(NAME) magpie provider refresh $(PROVIDER_ID) >/dev/null 2>&1 || true; \
		echo "reload 完成: provider $(PROVIDER_ID) 已重注册（端口/镜像变更须 make up 重建）"; \
	else \
		echo "backend_api 未配全——reload 仅清除既有 provider（配置后重跑生效）"; \
	fi
	@python3 $(SEED_KEYS) $(CONFIG_YAML) --name $(NAME)
