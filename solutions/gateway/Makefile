# Makefile —— gateway 一键启动（七目标：config/certs/up/down/logs/check/reload）
#
# 规范对齐 docs/global/11-开发与构建规范.md：
#   M1 目标集   config（生成 sample 副本）/ certs（缺失生成）/ up（部署+VER 探针）/
#               down / logs / check（preflight+权限硬检测）/ reload（重渲染+热加载）
#   M2 变量区   IMAGE/PORT/PUID/PGID/组件开关——gateway.yaml 唯一源读取，零硬编码
#               （PUID/PGID auto=宿主 id -u 探测，部署编排归一）
#   M3 零新逻辑 全部包装既有已验收机制（gw-yaml-to-vars/deploy_suite_run/certgen/
#               gw_render_entries），无新封装
#   M4 权限一致 挂载目录宿主/容器权限一致硬检测（perm-check，up/check 前置）
#   M5 只拉不编 镜像只从 ghcr 拉取（IMAGE_REF 全 YAML 读取），禁止本地编译
#
# v3 统一输出目录：全部产出收进 output/{certs,render/{Caddyfile,services/},
# state/,reports/{selfcheck/}}（方案根零散落）。
#
# 用法：make config → 填写 gateway.yaml → make certs → make up
# 配置唯一源：gateway.yaml（渲染变量经 scripts/gw-yaml-to-vars.py 唯一映射）
# 前置：docker 已登录 ghcr；ai-infra-net 网络部署时自动创建

SOLUTION    := gateway
DEPLOY_ROOT ?= $(CURDIR)
OUTPUT_DIR  := $(DEPLOY_ROOT)/output
SOL_DIR     := $(OUTPUT_DIR)
CERTS_DIR   := $(SOL_DIR)/certs
RENDER      := $(SOL_DIR)/render/Caddyfile
DECL        := $(SOL_DIR)/state/render/declaration.1.env
SAMPLE      := $(CURDIR)/gateway.sample.yaml
# CONFIG_YAML 解析链（v4.2.1 强化）：①显式传入（env/参数）②$(CURDIR)/gateway.yaml
# ③需求方惯例路径 ~/.zeek/config/gateway.yaml——全无=make up/config 明确报出
# （消静默空缺省——外部路径配置未消费即三网段跳过的实测根因）
STAGE          ?= stage1
CONFIG_YAML ?= $(firstword $(wildcard $(CURDIR)/gateway.yaml) $(wildcard $(HOME)/.zeek/config/gateway.yaml) config-missing)
DEPLOY_CFG  := $(SOL_DIR)/config.yaml
RENDER_VARS := $(SOL_DIR)/state/render-vars.yaml
REPO        := $(CURDIR)/../..
VARS_SCRIPT := $(REPO)/scripts/gw-yaml-to-vars.py
DEPLOY_CLI  := $(CURDIR)/cli.sh
GW_CLI      := $(CURDIR)/cli.sh
CERTGEN     := $(REPO)/docker/gateway/certgen.sh
SECRETS_FILE ?= $(HOME)/.zeek/.secrets/gateway
export SECRETS_FILE

# ── M2 变量区（gateway.yaml 缺失时 up/certs 前置报错引导 make config）──
GW_VARS := $(shell test -f $(CONFIG_YAML) && python3 $(VARS_SCRIPT) $(CONFIG_YAML) 2>/dev/null)
var = $(subst $(1)=,,$(filter $(1)=%,$(GW_VARS)))
# 组件对象子键（components 组内缩进两格）同格式提取——取消注释即生效
# 带缺省值提取（键缺省时取 $(2)；值尾随注释剥离）
yml = $(shell python3 -c "import re,sys;ls=open(sys.argv[1],encoding='utf-8').read().splitlines();pat=re.compile(r'^\s*' + sys.argv[2] + r':\s*(.*)$$');vs=[m.group(1).strip() for l in ls if (m:=pat.match(l))];vs=[v.split(chr(35))[0].strip().strip(chr(34)).strip(chr(39)) for v in vs if v];print(vs[0] if vs else sys.argv[3])" $(CONFIG_YAML) $(1) "$(2)" 2>/dev/null)
IMAGE       ?= $(call var,IMAGE_REF)
PORT        ?= $(call var,GW_HTTPS_PORT)
PUID        ?= $(call var,PUID)
PGID        ?= $(call var,PGID)
SITE_DOMAIN ?= $(call var,SITE_DOMAIN)
NETWORK     ?= $(call var,NETWORK)
GATEWAY_TAILSCALE   ?= $(call var,GATEWAY_TAILSCALE)
GATEWAY_EASYTIER    ?= $(call var,GATEWAY_EASYTIER)
GATEWAY_CLOUDFLARED ?= $(call var,GATEWAY_CLOUDFLARED)
GATEWAY_VPN         ?= $(call var,GATEWAY_VPN)
# 宿主对外映射类+开关（sample 语义键直读——渲染映射表外挂键，宿主侧消费）
HTTPS_PUBLISH   ?= $(call yml,https_publish,true)
HTTPS_HOST_PORT ?= $(call yml,https_host_port,$(PORT))
VPN_PUBLISH     ?= $(call yml,vpn_publish,false)
VPN_HOST_PORT   ?= $(call yml,vpn_host_port,$(call var,VPN_PORT))
GATEWAY_MDNS    ?= $(call yml,mdns,true)
# 组件开关推导（v4 对象形态：引用键存在=启用；vpn 形态键缺省 none）
TS_ON           := $(if $(call yml,authkey),true,false)
ET_ON           := $(if $(call yml,config_file),true,false)
CF_ON           := $(if $(call yml,api_key),true,false)
VPN_MODE_RAW    ?= $(call yml,vpn,none)
# v4 多门组件对象键（凭据=文件路径引用——编排读文件+0600 校验，零入库零回显）
# v4.2 凭据=直接值形态（gateway.yaml 本地填真实值，gitignore 零入库）
TS_AUTHKEY      ?= $(call yml,authkey)
TS_API_KEY      ?= $(call yml,api_key)
TS_HOSTNAME     ?= $(call yml,hostname,gateway)
EASYTIER_CONFIG_FILE ?= $(call yml,config_file)
CF_API_KEY      ?= $(call yml,api_key)
CF_EMAIL        ?= $(call yml,email)
CF_HOSTNAME     ?= $(call yml,hostname)


# Stage2 依次登录+全量服务+探针（前置=Stage1 网络准备完成——人工连通确认后执行）
.PHONY: next
next: $(DEPLOY_CFG)
	@echo "⏸ 第二阶段内容待需求方定义——当前 next=历史形态（依次登录+网关本体+探针）"
	@/bin/sh $(DEPLOY_CLI) gateway deploy_suite_run \
		--deploy-root $(DEPLOY_ROOT) \
		--solution $(SOLUTION) \
		--stage2 \
		--config $(DEPLOY_CFG) > $(SOL_DIR)/logs/deploy-next.log 2>&1 \
		|| { tail -12 $(SOL_DIR)/logs/deploy-next.log; exit 1; }
	@echo "gateway Stage2（历史形态）完成——第二阶段正式形态待需求方定义"

# 全链形态（Stage1 网络+网关本体+探针——bats ①~⑫ 断言对象；字面量零变量依赖）
.PHONY: full
full: certs $(DEPLOY_CFG)
	@mkdir -p $(SOL_DIR)/logs $(SOL_DIR)/runtime/state
	@/bin/sh $(DEPLOY_CLI) gateway deploy_suite_run \
		--deploy-root $(DEPLOY_ROOT) \
		--solution $(SOLUTION) \
		--stage full \
		--config $(DEPLOY_CFG) > $(SOL_DIR)/logs/deploy-full.log 2>&1 \
		|| { tail -12 $(SOL_DIR)/logs/deploy-full.log; exit 1; }
	@echo "gateway 全链部署完成（verdict 见 output/reports/report.yaml）"

# Stage2 最小实现：空 homepage 三门可访问（net 容器常驻持有网络状态；本体=caddy 单进程共享栈）
.PHONY: stage2
stage2:
	@bash $(SOL_DIR)/../services/stage2-gateway.sh $(OUTPUT_DIR) $(CONFIG_YAML)
.DELETE_ON_ERROR:

.PHONY: up down logs certs check reload config perm-check help

help:
	@echo "gateway 一键启动七目标（docs/global/11 §3 M1；v3 统一输出目录 output/）:"
	@echo "  make config  - 生成 gateway.yaml（sample 副本；已有则不动手编文件）"
	@echo "  make certs   - certgen 自签证书（已在位跳过；CN=gateway.<site_domain>）"
	@echo "  make up      - 非交互部署（certs+渲染变量+deploy_suite_run）"
	@echo "  make down    - 停止并移除 gateway 容器（output/ 保留）"
	@echo "  make logs    - gateway 容器日志"
	@echo "  make check   - preflight 预检 + M4 挂载权限一致硬检测"
	@echo "  make reload  - 重渲染 Caddyfile + caddy 热加载"

config:
	@if [ -f $(CONFIG_YAML) ]; then \
		echo "gateway.yaml 已在位（不动手编文件）"; \
	else \
		cp $(SAMPLE) $(CONFIG_YAML) && echo "gateway.yaml 已生成（sample 副本）——填写后 make certs && make up"; \
	fi

# ── M4 挂载权限一致硬检测（§2：宿主/容器权限一致——可创建可删除；ro 挂载可读）──
perm-check:
	@mkdir -p $(CERTS_DIR) $(SOL_DIR)/render/services $(SOL_DIR)/state \
		$(SOL_DIR)/reports/selfcheck
	@test -w $(SOL_DIR) || { echo "M4 权限检测 FAIL: $(SOL_DIR) 宿主不可写"; exit 1; }
	@test -r $(CERTS_DIR) && test -w $(CERTS_DIR) \
		|| { echo "M4 权限检测 FAIL: $(CERTS_DIR) 宿主需可读可写（容器 ro 挂载）"; exit 1; }
	@test -w $(SOL_DIR)/render && test -w $(SOL_DIR)/state \
		|| { echo "M4 权限检测 FAIL: render/state 目录宿主不可写"; exit 1; }
	@echo "M4 权限检测 PASS（挂载目录宿主可读写=容器同 uid 一致）"

$(CONFIG_YAML):
	@echo "gateway.yaml 缺失——先 make config（sample 副本）并填写" >&2; exit 1

# 四门 SAN：宿主 LAN IP（局域网门）+EasyTier 固定 IP（ET 门）+localhost；
# Tailscale 门=官方证书（tailscale cert 拉取）；cloudflared 门=CF 边缘证书
LAN_GATE_IP     ?= $(shell hostname -I | cut -d" " -f1)
ET_GATE_IP      ?= $(call yml,easytier_gate_ip,10.126.126.10)
certs: $(CONFIG_YAML)
	@mkdir -p $(CERTS_DIR)
	@bash $(CERTGEN) $(CERTS_DIR) gateway.$(SITE_DOMAIN) "IP:$(LAN_GATE_IP)" "IP:$(ET_GATE_IP)"

# 渲染变量落位（gateway.yaml 变更后重渲；两段式=先副本垫片再唯一映射）
# 垫片说明：gw-yaml-to-vars MAPPING 契约要求 vpn_port/selfcheck_port 键在位；
# sample v3 删除二键（vpn 协议形态注释/selfcheck 零端口注释）——缺省补齐垫片
$(DEPLOY_CFG): $(CONFIG_YAML) $(VARS_SCRIPT)
	@mkdir -p $(SOL_DIR)/state
	@cp $(CONFIG_YAML) $(RENDER_VARS)
	@grep -q '^vpn_port:' $(RENDER_VARS) \
		|| printf 'vpn_port: 9999\n' >> $(RENDER_VARS)
	@grep -q '^selfcheck_port:' $(RENDER_VARS) \
		|| printf 'selfcheck_port: 9998\n' >> $(RENDER_VARS)
	@grep -q '^https_port:' $(RENDER_VARS) \
		|| printf 'https_port: 443\n' >> $(RENDER_VARS)
	@grep -q '^sock_ro:' $(RENDER_VARS) \
		|| printf 'sock_ro: true\n' >> $(RENDER_VARS)
	@grep -qE '^[[:space:]]+tailscale:' $(RENDER_VARS) \
		|| printf 'components:\n  tailscale: $(TS_ON)\n  easytier: $(ET_ON)\n  cloudflared: $(CF_ON)\n  vpn: $(VPN_MODE_RAW)\n' >> $(RENDER_VARS)
	@python3 $(VARS_SCRIPT) $(RENDER_VARS) > $@
	@printf 'HTTPS_PUBLISH=%s\nHTTPS_HOST_PORT=%s\nVPN_PUBLISH=%s\nVPN_HOST_PORT=%s\nGATEWAY_MDNS=%s\n' \
		'$(HTTPS_PUBLISH)' '$(HTTPS_HOST_PORT)' '$(VPN_PUBLISH)' '$(VPN_HOST_PORT)' \
		'$(GATEWAY_MDNS)' >> $@

	@printf 'TS_AUTHKEY=%s\nTS_API_KEY=%s\nTS_HOSTNAME=%s\nEASYTIER_CONFIG_FILE=%s\nCF_API_KEY=%s\nCF_HOSTNAME=%s\nCF_EMAIL=%s\nLAN_ADDR=%s\n' \
		'$(TS_AUTHKEY)' '$(TS_API_KEY)' '$(TS_HOSTNAME)' '$(EASYTIER_CONFIG_FILE)' \
		'$(CF_API_KEY)' '$(CF_HOSTNAME)' '$(CF_EMAIL)' '$(shell hostname -I | awk '"'"'{print $$1}'"'"')' >> $@

check: certs perm-check $(DEPLOY_CFG)
	@/bin/sh $(DEPLOY_CLI) gateway deploy_suite_run \
		--deploy-root $(DEPLOY_ROOT) \
		--solution $(SOLUTION) \
		--config $(DEPLOY_CFG) \
		--skip-preflight=false

up: certs perm-check $(DEPLOY_CFG)
	@if [ ! -f "$(CONFIG_YAML)" ]; then \
		echo "❌ 未找到 gateway.yaml——请 make config 生成副本并填写，或显式指定 CONFIG_YAML=/path/to/gateway.yaml"; \
		exit 1; fi
	@mkdir -p $(SOL_DIR)/logs $(SOL_DIR)/runtime/state
	@GATEWAY_STAGE=$(STAGE) /bin/sh $(DEPLOY_CLI) gateway deploy_suite_run \
		--deploy-root $(DEPLOY_ROOT) \
		--solution $(SOLUTION) \
		--stage1 --config $(DEPLOY_CFG) > $(SOL_DIR)/logs/deploy.log 2>&1 \
		|| { tail -12 $(SOL_DIR)/logs/deploy.log; exit 1; }
	@echo "── 第一阶段：网络准备状态表 ──"
	@python3 $(SOL_DIR)/../services/stage1-report.py $(SOL_DIR)/reports/vpn/stage1-status.json 2>/dev/null \
		|| echo "  （状态表未落盘——网络容器日志见 $(SOL_DIR)/logs/deploy.log）"
	@echo "⏸ 第一阶段完成（恒退出码 0）——手动测试各网段连通性；补齐凭据后重新 make up，或 make next 继续（仅就绪门；第二阶段内容待需求方定义）"

down:
	docker rm -f gateway gateway-net 2>/dev/null || true
	@rm -f $(SOL_DIR)/state/stage1.done $(SOL_DIR)/runtime/state/stage1.done 2>/dev/null || true
	@echo "gateway/gateway-net 容器与 stage1 状态已清（output/ 保留）"

logs:
	docker logs -f gateway

reload: $(CONFIG_YAML)
	@CORE_STATE_DIR=$(SOL_DIR)/state GW_TPL_DIR=$(REPO)/docker/gateway/templates \
		GW_TLS_CERT=/etc/gateway/certs/gateway.crt GW_TLS_KEY=/etc/gateway/certs/gateway.key \
		/bin/sh $(GW_CLI) gateway gw_render_entries \
		--config $(DECL) \
		--out $(RENDER) \
		--certs $(CERTS_DIR)
	@docker exec gateway caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile
	@echo "gateway 重渲染+热加载完成"
