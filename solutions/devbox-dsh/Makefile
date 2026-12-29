# Makefile —— devbox-dsh 一键启动（规范 docs/global/11-开发与构建规范.md M1-M5：
# 包装既有已验收机制，零新封装）
#
# 用法：make config（或 cp devbox-dsh.sample.yaml devbox-dsh.yaml 按注释填写）→ make up
# 配置唯一源：devbox-dsh.yaml（sample=最全配置项版本；正式版 gitignore 不入公开仓）
# 值零硬编码：IMAGE/dev_user/PUID/PGID/ports/登录密码/FileBrowser 挂载根/卷挂载
#   /DSH profile/DSH Web 端口/DSH 数据目录 全部经 deploy/yaml-vars.sh 从 YAML 读取
#   （PUID/PGID auto=宿主 id -u/id -g 动态探测；dsh.version 仅作 check 口径比对，
#   镜像烘焙版由 CI ARG 定）
# 镜像策略（规范 §2）：只从 ghcr 拉取（CI 构建），禁止本地编译
# 端口策略：ports 为空 = 零 -p 映射（默认；容器间经 network 容器名互通）；
#   非空 = 按配置映射（调试暴露；拍板映射注释形态见 sample ports 节）
# 方案定位：devbox-dsh = devbox-ssh 全量继承（本 Makefile 与 solutions/devbox-ssh/Makefile
#   同构维护——SSH 演进原封拷贝+DSH 追加）+ dsh 第四程序（8080，DSH_HOME 随 HOME 卷持久）
# 部署期 ro bind-mount 补丁已移除（需求方验收指令③选「随本 PR 前置移除」记录）：
# entrypoint/supervisor conf 修复已随 CI 镜像 devbox-ssh:stable 固化——升级镜像后直接
# make up；升级已有部署时先 docker pull 新 stable 再 make up

SOLUTION        := devbox-dsh
SOL_DIR         := $(CURDIR)
CONFIG_YAML     ?= $(SOL_DIR)/devbox-dsh.yaml
SAMPLE_YAML     := $(SOL_DIR)/devbox-dsh.sample.yaml
YAML_VARS       := $(SOL_DIR)/deploy/yaml-vars.sh
RUN_DIR         := $(SOL_DIR)/.run
SSH_KEY         := $(RUN_DIR)/id_ed25519
SUPERVISOR_CONF := /etc/supervisor/supervisord-dsh.conf
BATS            ?= $(shell command -v bats 2>/dev/null || echo "$(HOME)/.local/bin/bats")

.PHONY: up down logs certs env check reload config plugins test help

help:
	@echo "devbox-dsh 一键启动目标集:"
	@echo "  make up      - 读 devbox-dsh.yaml 部署（ghcr 镜像；ports 默认零暴露，拍板映射注释形态见 sample；四服务就绪等待+DSH HTTP 探活+VER 探针）"
	@echo "  make down    - 停止并移除容器（按名过滤；home 数据卷保留——DSH profiles/插件随卷持久）"
	@echo "  make logs    - 容器日志（docker logs -f）"
	@echo "  make certs   - 部署 SSH keypair 缺失生成（.run/id_ed25519[.pub]，make up 自动调用）"
	@echo "  make check   - 预检（docker/yaml/镜像/端口冲突/dsh 版本一致性/挂载权限一致硬检测/运行态体检）"
	@echo "  make reload  - supervisor reread+update 热加载（结构性变更仍需 down+up 重建）"
	@echo "  make config  - 从 sample 生成 devbox-dsh.yaml（已存在则不覆盖）"
	@echo "  make plugins - 容器内 dsh-plugins 脚本透传（ARGS=\"installed|available|pending|install <插件名>...|backup|restore\"）"
	@echo "  make test    - bats 功能测试（tests/devbox-dsh.bats，20 测试块：①-⑮ 继承 devbox-ssh + ⑯a-e DSH 专属：安装/服务+token/插件装更/烘焙对照/store 同源）"

config:
	@if [ -f "$(CONFIG_YAML)" ]; then \
		echo "已存在: $(CONFIG_YAML)（手编后 make up 生效）"; \
	else \
		cp "$(SAMPLE_YAML)" "$(CONFIG_YAML)"; \
		echo "已生成: $(CONFIG_YAML)（按逐项注释填写后 make up）"; \
	fi

certs:
	@mkdir -p "$(RUN_DIR)"; \
	if [ ! -f "$(SSH_KEY)" ]; then \
		ssh-keygen -t ed25519 -N '' -f "$(SSH_KEY)" -C "$(SOLUTION)-deploy" -q; \
		chmod 600 "$(SSH_KEY)"; \
		echo "[certs] 部署密钥已生成: $(SSH_KEY)"; \
	else \
		echo "[certs] 部署密钥已存在: $(SSH_KEY)"; \
	fi

up: certs env
	@set -eu; \
	set -a; . ./.env; set +a; \
	mkdir -p "$$WORK_DIR" "$$HOME_DIR" "$$DSH_HOME_HOST"; \
	chown -R -h "$$PUID:$$PGID" "$$WORK_DIR" "$$HOME_DIR" "$$DSH_HOME_HOST" 2>/dev/null || true; \
	docker network inspect "$$NETWORK" >/dev/null 2>&1 || docker network create "$$NETWORK" >/dev/null; \
	rm -f compose/docker-compose.ports.yml; \
	PORTS_OVR=""; \
	if [ -n "$$PORTS" ]; then \
		{ echo "services:"; echo "  devbox-dsh:"; echo "    ports:"; for pair in $$PORTS; do echo "      - \"$$pair\""; done; } > compose/docker-compose.ports.yml; \
		PORTS_OVR="-f compose/docker-compose.ports.yml"; \
		echo "[up] 端口映射: $$PORTS"; \
	else \
		echo "[up] 端口: 零暴露（ports 空——容器名直连）"; \
	fi; \
	docker compose -f compose/docker-compose.yml $$PORTS_OVR --env-file .env up -d; \
	for i in $$(seq 1 150); do \
		n=$$(docker exec "$$CONTAINER" supervisorctl -c /etc/supervisor/supervisord-dsh.conf status 2>/dev/null | grep -cE '^(sshd|ttyd|filebrowser|dsh)[[:space:]]+RUNNING' || true); \
		[ "$$n" = "4" ] && break; sleep 2; \
	done; \
	IP=$$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$$CONTAINER" 2>/dev/null || true); \
	TOK=$$(docker exec "$$CONTAINER" sh -c "grep -oE 'token=[A-Za-z0-9]{20,}' /tmp/devbox-logs/devbox-dsh.log 2>/dev/null | tail -1 | cut -d= -f2" 2>/dev/null || true); \
	echo "[devbox] 容器 $$CONTAINER（IP $$IP）服务: sshd 22 | ttyd 7681 | filebrowser 8081 | dsh web $$DSH_WEB_PORT（宿主映射 $$PORTS）"; \
	if [ -n "$$TOK" ]; then echo "[devbox] dsh 登录链接: http://$$IP:$$DSH_WEB_PORT/?token=$$TOK（token 每次重启轮换；装 startup-auth 后=用户名/密码会话）"; fi; \
	echo "[devbox] compose 形态: 环境配置=.env（make env 渲染）；数据目录=runtime/（用户自管 git 备份，见 USAGE §3）"

# .env 渲染（配置唯一源=devbox-dsh.yaml 经 yaml-vars 同源生成；0600 不入库）
env: certs
	@set -eu; \
	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; \
	PUID_RES="$$PUID"; [ "$$PUID_RES" = "auto" ] && PUID_RES="$$(id -u)" || true; \
	PGID_RES="$$PGID"; [ "$$PGID_RES" = "auto" ] && PGID_RES="$$(id -g)" || true; \
	WORK_ABS="$$(mkdir -p "$$WORK_DIR_RAW" && cd "$$WORK_DIR_RAW" && pwd)"; \
	HOME_ABS="$$(mkdir -p "$$HOME_VOL" && cd "$$HOME_VOL" && pwd)"; \
	DSH_ABS="$$(mkdir -p "$$DSH_HOME_HOST_RAW" && cd "$$DSH_HOME_HOST_RAW" && pwd)"; \
	case "$$FB_ROOT_RAW" in \[*\]) fl=$$(printf '%s' "$$FB_ROOT_RAW" | tr -d '[]' | tr ',' ' ');; *) fl="$$FB_ROOT_RAW";; esac; \
	first=1; FB_ROOT=""; FB_EXTRA=""; \
	for item in $$fl; do \
		case "$$item" in \
			home) tgt="/home/$$DEV_USER" ;; \
			work) tgt="/work" ;; \
			/*) tgt="$$item" ;; \
			*) echo "ERROR: filebrowser_root 非法: $$item"; exit 2 ;; \
		esac; \
		if [ "$$first" = "1" ]; then FB_ROOT="$$tgt"; first=0; else FB_EXTRA="$$FB_EXTRA $${item}:$$tgt"; fi; \
	done; \
	[ -n "$$FB_ROOT" ] || { echo "ERROR: filebrowser_root 不能为空"; exit 2; }; \
	PUB=""; [ -f "$(SSH_KEY).pub" ] && PUB="$$(cat $(SSH_KEY).pub)"; \
	{ \
	  echo "COMPOSE_PROJECT_NAME='$$CONTAINER'"; \
	  echo "CONTAINER='$$CONTAINER'"; \
	  echo "IMAGE='$$IMAGE'"; \
	  echo "NETWORK='$$NETWORK'"; \
	  echo "RESTART_POLICY='unless-stopped'"; \
	  echo "TZ='$$TZ'"; \
	  echo "DEV_USER='$$DEV_USER'"; \
	  echo "PUID='$$PUID_RES'"; \
	  echo "PGID='$$PGID_RES'"; \
	  echo "USER_PASSWORD='$$USER_PASSWORD'"; \
	  echo "SSH_PUBKEY='$$PUB'"; \
	  echo "FB_ROOT='$$FB_ROOT'"; \
	  echo "FB_EXTRA='$$FB_EXTRA'"; \
	  echo "PORTS='$$PORTS'"; \
	  echo "DSH_WEB_PORT='$$DSH_WEB_PORT'"; \
	  echo "DSH_PROFILE='$$DSH_PROFILE'"; \
	  echo "DSH_TRUSTED_HOSTS='$$DSH_TRUSTED_HOSTS'"; \
	  echo "WORK_DIR='$$WORK_ABS'"; \
	  echo "HOME_DIR='$$HOME_ABS'"; \
	  echo "DSH_HOME_HOST='$$DSH_ABS'"; \
	} > .env; \
	chmod 600 .env; \
	echo "[env] .env 渲染完成（同源=devbox-dsh.yaml；0600 不入库）"

down:
	@[ -f .env ] || { echo "ERROR: .env 缺失（先 make env）"; exit 2; }; \
	docker compose -f compose/docker-compose.yml --env-file .env down; \
	echo "[down] 容器已移除（数据目录 runtime/ 保留——bind 不删）"

logs:
	@[ -f .env ] || { echo "ERROR: .env 缺失（先 make env）"; exit 2; }; \
	docker compose -f compose/docker-compose.yml --env-file .env logs -f devbox-dsh

check:
	@set -eu; \
	echo "[check 1/8] docker daemon 可达"; \
	docker info --format '  ok: server {{index .ServerVersion}}' >/dev/null; \
	echo "[check 2/8] devbox-dsh.yaml 存在"; \
	[ -f "$(CONFIG_YAML)" ] || { echo "  缺少 $(CONFIG_YAML)——make config 生成后填写"; exit 2; }; \
	echo "  ok: $(CONFIG_YAML)"; \
	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; \
	PUID_RES="$$PUID"; [ "$$PUID_RES" = "auto" ] && PUID_RES="$$(id -u)" || true; \
	PGID_RES="$$PGID"; [ "$$PGID_RES" = "auto" ] && PGID_RES="$$(id -g)" || true; \
	echo "[check 3/8] 镜像可获取: $$IMAGE"; \
	if docker image inspect "$$IMAGE" >/dev/null 2>&1; then echo "  ok: 本地已有"; \
	elif docker manifest inspect "$$IMAGE" >/dev/null 2>&1; then echo "  ok: ghcr 可拉取"; \
	else echo "  FAIL: 镜像不可获取"; exit 1; fi; \
	echo "[check 4/8] 归一参数（值唯一源=YAML，零硬编码）"; \
	echo "  ok: dev_user=$$DEV_USER PUID=$$PUID_RES PGID=$$PGID_RES work=$$WORK_DIR_RAW home_bind=$$HOME_VOL network=$$NETWORK"; \
	echo "  ok: dsh profile=$$DSH_PROFILE web_port=$$DSH_WEB_PORT home=$$DSH_HOME_DIR version口径=$${DSH_VERSION:-未填=仅镜像烘焙版}"; \
	echo "[check 5/8] 宿主端口冲突"; \
	if [ -z "$$PORTS" ]; then echo "  ok: 零暴露（ports 空，无宿主映射）"; else \
		if command -v ss >/dev/null 2>&1; then \
			conflict=0; \
			held=$$(docker port "$$CONTAINER" 2>/dev/null | grep -oE ':[0-9]+$$' | tr -d ':' | sort -u || true); \
			for pair in $$PORTS; do hp="$${pair%%:*}"; \
				if echo "$$held" | grep -qx "$$hp"; then continue; fi; \
				if ss -ltn 2>/dev/null | awk '{print $$4}' | grep -q ":$$hp$$"; then echo "  FAIL: 宿主端口 $$hp 已被占用"; conflict=1; fi; \
			done; \
			[ "$$conflict" = "0" ] && echo "  ok: 所选宿主端口空闲（本容器已发布端口除外）" || exit 1; \
		else echo "  skip: ss 不可用，跳过冲突检测"; fi; \
	fi; \
	echo "[check 6/8] 运行态体检（容器在跑时）"; \
	if docker inspect "$$CONTAINER" >/dev/null 2>&1; then \
		if docker exec -u "$$DEV_USER" "$$CONTAINER" sh -c "touch '/work/.devbox-rw-probe' && rm -f '/work/.devbox-rw-probe'" 2>/dev/null; then \
			echo "  ok: 挂载目录宿主/容器权限一致（/work 容器内可创建可删除——硬性检测通过）"; \
		else \
			echo "  FAIL: 挂载目录容器内不可写（PUID/PGID 与宿主不一致？）"; exit 1; \
		fi; \
		docker exec "$$CONTAINER" supervisorctl -c /etc/supervisor/supervisord-dsh.conf status; \
	else \
		echo "  skip: 容器未运行（make up 后重跑本目标可看运行态检测）"; \
	fi; \
	echo "[check 7/8] DSH 版本一致性（YAML dsh.version 口径 vs 镜像烘焙版；容器在跑且口径已填时）"; \
	if docker inspect "$$CONTAINER" >/dev/null 2>&1 && [ -n "$$DSH_VERSION" ]; then \
		BAKED=$$(docker exec "$$CONTAINER" dsh --version 2>/dev/null || echo unknown); \
		if [ "$$BAKED" = "$$DSH_VERSION" ]; then echo "  ok: dsh $$BAKED（YAML 口径=镜像一致）"; \
		else echo "  WARN: YAML dsh.version=$$DSH_VERSION ≠ 镜像烘焙版 $$BAKED（CI 调 ARG 重建镜像或同步 YAML 口径）"; fi; \
	else \
		echo "  skip: 容器未运行或 YAML dsh.version 未填"; \
	fi; \
	echo "[check 8/8] dsh_home 宿主挂载权限一致（容器在跑时）"; \
	if docker inspect "$$CONTAINER" >/dev/null 2>&1; then \
		if docker exec -u "$$DEV_USER" "$$CONTAINER" sh -c "touch '/home/dev/.dsh/.dsh-home-probe' && rm -f '/home/dev/.dsh/.dsh-home-probe'" 2>/dev/null; then \
			echo "  ok: dsh_home 宿主/容器权限一致（dev 容器内可创建可删除——硬性检测通过）"; \
		else \
			echo "  FAIL: dsh_home 挂载容器内不可写（PUID/PGID 与宿主不一致？）"; exit 1; \
		fi; \
	else \
		echo "  skip: 容器未运行"; \
	fi; \
	echo "[check] 全部通过"

reload:
	@set -eu; \
	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; \
	echo "[reload] supervisor reread+update 热加载: $$CONTAINER"; \
	docker exec "$$CONTAINER" supervisorctl -c /etc/supervisor/supervisord-dsh.conf reread; \
	docker exec "$$CONTAINER" supervisorctl -c /etc/supervisor/supervisord-dsh.conf update; \
	docker exec "$$CONTAINER" supervisorctl -c /etc/supervisor/supervisord-dsh.conf status; \
	echo "[reload] 完成（结构性变更 dev_user/PUID/PGID/ports/卷挂载/image/DSH 端口需 make down && make up 重建）"

# 容器内插件管理脚本透传（镜像=干净基座；用法见容器内 dsh-plugins 无参输出）
# 例: make plugins ARGS="install dsh-cnb dsh-mnemon" / make plugins ARGS="installed"
#     make plugins ARGS="available" / make plugins ARGS="pending" / backup|restore
plugins:
	@set -eu; 	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; 	docker exec "$$CONTAINER" dsh-plugins ${ARGS:-installed}

test:
	@if [ -f "$(CONFIG_YAML)" ]; then eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))" || true; fi; \
	case "$$FB_ROOT_RAW" in \[*\]) fl=$$(printf '%s' "$$FB_ROOT_RAW" | tr -d '[]' | tr ',' ' ');; *) fl="$$FB_ROOT_RAW";; esac; \
	first=1; FB_ROOT=""; FB_EXTRA=""; \
	for item in $$fl; do \
		case "$$item" in \
			home) t="/home/$${DEV_USER:-dev}" ;; \
			work) t="/work" ;; \
			/*) t="$$item" ;; \
			*) continue ;; \
		esac; \
		if [ "$$first" = "1" ]; then FB_ROOT="$$t"; first=0; else FB_EXTRA="$$FB_EXTRA $${item}:$$t"; fi; \
	done; \
	DEVBOX_CONTAINER="$${CONTAINER:-$(SOLUTION)}" \
	DEVBOX_DEV_USER="$${DEV_USER:-dev}" \
	DEVBOX_SSH_KEY="$(SSH_KEY)" \
	DEVBOX_PORTS="$${PORTS:-}" \
	DEVBOX_USER_PASSWORD="$${USER_PASSWORD:-123}" \
	DEVBOX_FB_KIND="$${FB_ROOT_RAW:-home}" \
	DEVBOX_FB_ROOT="$$FB_ROOT" \
	DEVBOX_FB_EXTRA="$$FB_EXTRA" \
	DEVBOX_DSH_PROFILE="$${DSH_PROFILE:-web}" \
	DEVBOX_DSH_WEB_PORT="$${DSH_WEB_PORT:-8080}" \
	DEVBOX_DSH_VERSION="$${DSH_VERSION:-}" \
	DEVBOX_DSH_HOME_C="$${DSH_HOME_DIR:-}" \
	"$(BATS)" "$(SOL_DIR)/tests/devbox-dsh.bats"
