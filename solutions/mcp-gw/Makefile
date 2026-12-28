# Makefile —— mcp-gw 一键启动（完全自包含：直连 docker run，零跨方案依赖）
#
# 重构记录（需求方 2026-12-28 拍板）：DEPLOY_CLI（gateway deploy_suite_run）跨方案
# 依赖移除——up/check 改直连 docker run 形态（沿 devbox-ssh 最新实现：零暴露默认/
# ports 注释态 1:1/env 注入/labels/PROBE 就绪探针）；deploy/declaration.tpl 与
# answers.env 删除（选型：labels/probe/env 并入本文件变量区——直连形态无需声明模板）；
# yaml 解析=方案内 deploy/yaml-vars.sh（官方 env 键名扁平直读零翻译）。
# M1 规范例外注记：certs 目标删除——mcp-gw 无 TLS 消费（TLS 由 gateway 终止），
# certgen 跨方案引用随之消除。
#
# 用法：make config（或 cp mcp-gw.sample.yaml mcp-gw.yaml 按注释填写）→ make up
#       或外部凭证直读：make up CONFIG_YAML=/home/jenkins/.zeek/.secrets/mcp-gw.yaml
# 配置唯一源：mcp-gw.yaml（官方 env 键名扁平形态；正式版 gitignore 不入公开仓）
# 端口策略：ports 注释态 = 零暴露（默认；经 gateway /mcp 反代或同网容器名互通）；
#   取消注释 = 1:1 直映射（需求方拍板：禁 127.0.0.1 回环前缀）
# 验收：bats solutions/mcp-gw/tests/mcp-gw.bats（13 用例，全部只读断言）

SOLUTION      := mcp-gw
SOL_DIR       := $(CURDIR)
CONFIG_YAML   ?= $(SOL_DIR)/mcp-gw.yaml
SAMPLE_YAML   := $(SOL_DIR)/mcp-gw.sample.yaml
YAML_VARS     := $(SOL_DIR)/deploy/yaml-vars.sh
IMAGE_DFLT    := ghcr.io/zeek-zhao/ai-infra/mcp-gw:stable
CPORT_DFLT    := 8888
NETWORK_DFLT  := ai-infra-net

.PHONY: up down logs check reload config help

help:
	@echo "mcp-gw 一键启动目标集:"
	@echo "  make up      - 读 mcp-gw.yaml 直连 docker run 部署（env 注入/labels/PROBE 就绪探针）"
	@echo "                 外部凭证直读: make up CONFIG_YAML=/home/jenkins/.zeek/.secrets/mcp-gw.yaml"
	@echo "  make check   - 预检（docker/yaml/镜像/ports 形态/network）"
	@echo "  make reload  - 凭证/配置热生效（容器重建重读 env）"
	@echo "  make logs    - 容器日志（docker logs -f）"
	@echo "  make down    - 停止并移除容器（按名过滤）"
	@echo "  make config  - 从 sample 生成 mcp-gw.yaml（已存在则不覆盖）"
	@echo "  bats tests/mcp-gw.bats - 13 用例验收（含 L3 ⑩-⑬ 逐站真实调用）"

config:
	@if [ -f "$(CONFIG_YAML)" ]; then \
		echo "已存在: $(CONFIG_YAML)（手编后 make up 生效）"; \
	else \
		cp "$(SAMPLE_YAML)" "$(CONFIG_YAML)"; \
		echo "已生成: $(CONFIG_YAML)（按逐项注释填写后 make up）"; \
	fi

check:
	@set -eu; \
	echo "[check 1/5] docker daemon 可达"; \
	docker info --format '  ok: server {{index .ServerVersion}}' >/dev/null; \
	echo "[check 2/5] mcp-gw.yaml 存在"; \
	[ -f "$(CONFIG_YAML)" ] || { echo "  缺少 $(CONFIG_YAML)——make config 生成后填写"; exit 2; }; \
	echo "  ok: $(CONFIG_YAML)"; \
	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; \
	echo "[check 3/5] 镜像可获取: $${IMAGE:-$(IMAGE_DFLT)}"; \
	docker image inspect "$${IMAGE:-$(IMAGE_DFLT)}" >/dev/null 2>&1 || echo "  （本地暂无——make up 自动拉取）"; \
	echo "[check 4/5] ports 形态"; \
	for pair in $${PORTS:-}; do \
		case "$$pair" in \
			*:*:*|*[!0-9]*:*) echo "  ERROR: ports 形态非法: $$pair（应为 host:container 数字对，1:1 禁回环前缀）"; exit 2 ;; \
			*:*) ;; \
			*) echo "  ERROR: ports 形态非法: $$pair（应为 host:container 数字对，1:1 禁回环前缀）"; exit 2 ;; \
		esac; \
	done; \
	echo "  ok: $${PORTS:-零暴露（注释态）}"; \
	echo "[check 5/5] network: $${NETWORK:-$(NETWORK_DFLT)}"; \
	docker network inspect "$${NETWORK:-$(NETWORK_DFLT)}" >/dev/null 2>&1 && echo "  ok: 已存在" || echo "  （不存在——make up 自动创建）"; \
	echo "[check] 全部通过"

up:
	@set -eu; \
	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; \
	IMAGE="$${IMAGE:-$(IMAGE_DFLT)}"; \
	CPORT="$${CONTAINER_PORT:-$(CPORT_DFLT)}"; \
	NETWORK="$${NETWORK:-$(NETWORK_DFLT)}"; \
	PUID_RES="$${PUID:-auto}"; [ "$$PUID_RES" = "auto" ] && PUID_RES="$$(id -u)" || true; \
	PGID_RES="$${PGID:-auto}"; [ "$$PGID_RES" = "auto" ] && PGID_RES="$$(id -g)" || true; \
	for pair in $${PORTS:-}; do \
		case "$$pair" in \
			*:*:*|*[!0-9]*:*) echo "ERROR: ports 形态非法: $$pair（应为 host:container 数字对，1:1 禁回环前缀）"; exit 2 ;; \
			*:*) ;; \
			*) echo "ERROR: ports 形态非法: $$pair（应为 host:container 数字对，1:1 禁回环前缀）"; exit 2 ;; \
		esac; \
	done; \
	docker image inspect "$$IMAGE" >/dev/null 2>&1 || docker pull "$$IMAGE" >/dev/null; \
	docker network inspect "$$NETWORK" >/dev/null 2>&1 || docker network create "$$NETWORK" >/dev/null; \
	docker rm -f mcp-gw >/dev/null 2>&1 || true; \
	set --; \
	set -- "$$@" --name mcp-gw --hostname mcp-gw --network "$$NETWORK" --restart unless-stopped; \
	set -- "$$@" -e "PUID=$$PUID_RES" -e "PGID=$$PGID_RES"; \
	for pair in $${PORTS:-}; do set -- "$$@" -p "$$pair"; done; \
	set -- "$$@" -l "ai-infra.service.port=$$CPORT" -l "ai-infra.service.path=/mcp" -l "ai-infra.service.name=mcp-gw"; \
	set -- "$$@" -e "GITHUB_PERSONAL_ACCESS_TOKEN=$${GITHUB_PERSONAL_ACCESS_TOKEN:-}"; \
	set -- "$$@" -e "GITHUB_MCP_TOKEN=$${GITHUB_PERSONAL_ACCESS_TOKEN:-}"; \
	set -- "$$@" -e "JENKINS_URL=$${JENKINS_URL:-}" -e "JENKINS_USER=$${JENKINS_USER:-}" -e "JENKINS_API_TOKEN=$${JENKINS_API_TOKEN:-}"; \
	set -- "$$@" -e "JENKINS_USERNAME=$${JENKINS_USER:-}"; \
	set -- "$$@" -e "GERRIT_URL=$${GERRIT_URL:-}" -e "GERRIT_USERNAME=$${GERRIT_USERNAME:-}"; \
	set -- "$$@" -e "GERRIT_AUTH_TOKEN=$${GERRIT_AUTH_TOKEN:-}" -e "GERRIT_HTTP_PASSWORD=$${GERRIT_AUTH_TOKEN:-}"; \
	set -- "$$@" -e "CONFLUENCE_URL=$${CONFLUENCE_URL:-}" -e "CONFLUENCE_PERSONAL_TOKEN=$${CONFLUENCE_PERSONAL_TOKEN:-}"; \
	set -- "$$@" -e "JIRA_URL=$${JIRA_URL:-}" -e "JIRA_PERSONAL_TOKEN=$${JIRA_PERSONAL_TOKEN:-}"; \
	docker run -d "$$@" "$$IMAGE" >/dev/null; \
	echo "[up] 镜像: $$IMAGE"; \
	[ -n "$${PORTS:-}" ] && echo "[up] 端口映射(直连): $$PORTS" || echo "[up] 端口: 零暴露（ports 注释态；经 gateway /mcp 反代或同网容器名访问）"; \
	echo "[up] 运行身份: PUID=$$PUID_RES PGID=$$PGID_RES（entrypoint 归一，宿主身份）"; \
	echo "[up] 凭证注入: 四站 env（gerrit auth_token 双键/github 双键——值不回显）"; \
	i=0; ok=0; \
	while [ $$i -lt 90 ]; do \
		docker exec mcp-gw curl -s -o /dev/null --max-time 2 http://127.0.0.1:8888/ 2>/dev/null && { ok=1; break; } || true; \
		i=$$((i + 1)); sleep 1; \
	done; \
	[ "$$ok" = "1" ] || { echo "ERROR: 90s 未就绪（make logs 排查）"; docker logs --tail 50 mcp-gw || true; exit 1; }; \
	echo "[up] mcp-gw 就绪（supergateway sse :$$CPORT 监听）"; \
	echo "[up] 四站 sse 端点: 8888 github | 8890 gerrit | 8891 atlassian | 8892 jenkins（接入配置见 USAGE §②）"; \
	echo "[up] 逐站测试: bats tests/mcp-gw.bats（13 用例含 L3 ⑩-⑬）——分站可复制命令见 TESTING.md §4"

reload:
	@echo "[reload] 重合成+重建容器（凭证/配置立即生效）"
	@$(MAKE) --no-print-directory up

down:
	@docker rm -f mcp-gw 2>/dev/null && echo "[down] mcp-gw 容器已移除（按名过滤）" || echo "[down] 容器不存在"

logs:
	@exec docker logs -f mcp-gw
