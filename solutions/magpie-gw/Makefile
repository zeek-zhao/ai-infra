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

# backend_api 子键读取（api_key 只进 shell 变量/stdin，不回显）
BACKEND_GET = python3 -c 'import yaml,sys;d=yaml.safe_load(open(sys.argv[1]));b=d.get("backend_api") or {};print(b.get(sys.argv[2],"") or "")' $(CONFIG_YAML)

.PHONY: help config up down logs certs check reload

help:
	@echo "magpie-gw 七目标（官方镜像直跑）:"
	@echo "  make config - 生成 magpie-gw.yaml 初稿（=样例副本；gitignore 不入库）"
	@echo "  make up     - 部署启动（读 magpie-gw.yaml；backend_api 全填时自动注册 provider，key 走 stdin）"
	@echo "  make down   - 停止并移除容器（卷 $(VOLUME) 与网络 $(NETWORK) 保留）"
	@echo "  make logs   - 容器日志"
	@echo "  make certs  - 生成自签证书（tls.enabled=true 时由 up 自动挂载）"
	@echo "  make check  - 预检（配置结构/镜像可达/网关就绪）"
	@echo "  make reload - 重注册 backend_api provider（不重建容器；端口/镜像变更须 make up）"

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
	@docker network inspect $(NETWORK) >/dev/null 2>&1 || docker network create $(NETWORK)
	@docker rm -f $(NAME) >/dev/null 2>&1 || true
	@docker run -d --name $(NAME) $$($(DEPLOY_ARGS) $(CONFIG_YAML) --image $(IMAGE) --volume $(VOLUME) --network $(NETWORK) --certs $(CERTS_DIR))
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
