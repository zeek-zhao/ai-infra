# Makefile —— devbox-ssh 一键启动（规范 docs/global/11-开发与构建规范.md M1-M5：
# 包装既有已验收机制，零新封装）
#
# 用法：make config（或 cp devbox-ssh.sample.yaml devbox-ssh.yaml 按注释填写）→ make up
# 配置唯一源：devbox-ssh.yaml（sample=最全配置项版本；正式版 gitignore 不入公开仓）
# 值零硬编码：IMAGE/dev_user/PUID/PGID/ports/登录密码/FileBrowser 挂载根/卷挂载
#   全部经 deploy/yaml-vars.sh 从 YAML 读取（PUID/PGID auto=宿主 id -u/id -g 动态探测）
# 镜像策略（规范 §2）：只从 ghcr 拉取（CI 构建），禁止本地编译
# IMAGE 切换（yaml image 键，make up 自动拉取对应形态）：
#   devbox-ssh:stable        = SSH 精简形态（默认）
#   devbox-ssh-plus:stable   = Plus 调试形态（+debug 工具集 gdb/strace/lsof/htop/
#     valgrind/sysstat；tcpdump 待镜像补装——缺口已上报）——bats ⑯⑰ 自动启用
# 端口策略：ports 为空 = 零 -p 映射（默认；容器间经 network 容器名互通）；
#   非空 = 按配置映射（调试暴露）
# 部署期 ro bind-mount 补丁已移除（需求方验收指令③选「随本 PR 前置移除」记录）：
# entrypoint/supervisor conf 修复已随 CI 镜像 devbox-ssh:stable 固化（Dockerfile
# alternatives 补链 + conf 参数化 + CMD 单归一链）——升级镜像后直接 make up；
# 升级已有部署时先 docker pull 新 stable 再 make up
# compose 形态（需求方拍板，沿 devbox-dsh PR #140 多映射 override 实测形态）：
#   up/down/logs = compose 薄层（docker compose -f compose/docker-compose.yml
#   --env-file .env；ports 多映射经 compose/docker-compose.ports.yml 动态 override）
#   配置唯一源=devbox-ssh.yaml；.env=`make env` 同源渲染产物（0600 不入库）；
#   数据目录=runtime/ 全 bind 归拢（work 同路径+/work+home；命名卷退役形态，
#   旧卷迁移见 README）

SOLUTION        := devbox-ssh
SOL_DIR         := $(CURDIR)
CONFIG_YAML     ?= $(SOL_DIR)/devbox-ssh.yaml
SAMPLE_YAML     := $(SOL_DIR)/devbox-ssh.sample.yaml
YAML_VARS       := $(SOL_DIR)/deploy/yaml-vars.sh
RUN_DIR         := $(SOL_DIR)/.run
SSH_KEY         := $(RUN_DIR)/id_ed25519
SERVICES_DIR    := $(SOL_DIR)/services
COMPOSE_DIR     := $(SOL_DIR)/compose
ENV_FILE        := $(SOL_DIR)/.env
PORTS_OVR       := $(COMPOSE_DIR)/docker-compose.ports.yml
SUPERVISOR_CONF := /etc/supervisor/supervisord-ssh.conf
BATS            ?= $(shell command -v bats 2>/dev/null || echo "$(HOME)/.local/bin/bats")

.PHONY: up down logs certs env check reload config test help

help:
	@echo "devbox-ssh 一键启动目标集:"
	@echo "  make up      - compose 薄层部署（up 依赖 certs+env；ports 多映射 override 动态生成；三服务就绪等待+VER 探针+横幅）"
	@echo "  make env     - .env 渲染（devbox-ssh.yaml 经 yaml-vars 同源生成；0600 不入库；路径归一 runtime/）"
	@echo "                 IMAGE 切换：yaml image 键填 devbox-ssh-plus:stable 即 Plus 调试形态（+debug 工具集），make env/up 自动生效"
	@echo "  make down    - compose down（按项目移除；runtime/ 数据目录保留——bind 不删）"
	@echo "  make logs    - compose logs -f devbox-ssh"
	@echo "  make certs   - 部署 SSH keypair 缺失生成（.run/id_ed25519[.pub]，env/up 自动调用）"
	@echo "  make check   - 预检（docker/yaml/镜像/端口冲突/挂载权限一致硬检测/运行态体检）"
	@echo "  make reload  - supervisor reread+update 热加载（结构性变更仍需 down+up 重建）"
	@echo "  make config  - 从 sample 生成 devbox-ssh.yaml（已存在则不覆盖）"
	@echo "  make test    - bats 功能测试（tests/devbox-ssh.bats，①-⑲：功能实证+plus 门+compose 链 smoke）"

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

env: certs
	@set -eu; \
	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; \
	[ -n "$$IMAGE" ] || { echo "ERROR: devbox-ssh.yaml 缺 image（ghcr 镜像引用）"; exit 2; }; \
	PUID_RES="$$PUID"; [ "$$PUID_RES" = "auto" ] && PUID_RES="$$(id -u)" || true; \
	PGID_RES="$$PGID"; [ "$$PGID_RES" = "auto" ] && PGID_RES="$$(id -g)" || true; \
	WORK_ABS="$$(mkdir -p "$$WORK_DIR_RAW" && cd "$$WORK_DIR_RAW" && pwd)"; \
	chown "$$PUID_RES:$$PGID_RES" "$$WORK_ABS" 2>/dev/null || true; \
	case "$$HOME_VOL" in \
		/*|./*) HOME_ABS="$$(mkdir -p "$$HOME_VOL" && cd "$$HOME_VOL" && pwd)" ;; \
		*) echo "ERROR: volumes.home=$$HOME_VOL 为 named volume（make 链遗留形态）——compose 形态请用宿主路径（默认 ./runtime/dev-home）；旧卷迁移见 README §迁移"; exit 2 ;; \
	esac; \
	chown -R "$$PUID_RES:$$PGID_RES" "$$HOME_ABS" 2>/dev/null || true; \
	case "$$FB_ROOT_RAW" in \[*\]) FB_LIST="$$(printf '%s' "$$FB_ROOT_RAW" | tr -d '[]' | tr ',' ' ')";; *) FB_LIST="$$FB_ROOT_RAW";; esac; \
	first=1; FB_ROOT=""; FB_EXTRA=""; \
	for item in $$FB_LIST; do \
		case "$$item" in \
			home) tgt="/home/$$DEV_USER" ;; \
			work) tgt="/work" ;; \
			/*) tgt="$$item" ;; \
			*) echo "ERROR: filebrowser_root 非法: $$item（home | work | /容器绝对路径 | 列表）"; exit 2 ;; \
		esac; \
		if [ "$$first" = "1" ]; then FB_ROOT="$$tgt"; first=0; else FB_EXTRA="$$FB_EXTRA $${item}:$$tgt"; fi; \
	done; \
	[ -n "$$FB_ROOT" ] || { echo "ERROR: filebrowser_root 不能为空"; exit 2; }; \
	for pair in $$PORTS; do \
		case "$$pair" in \
			*:*:*|*[!0-9]*:*) echo "ERROR: ports 形态非法: $$pair（应为 host:container 数字对）"; exit 2 ;; \
			*:*) ;; \
			*) echo "ERROR: ports 形态非法: $$pair（应为 host:container 数字对）"; exit 2 ;; \
		esac; \
	done; \
	chmod 0755 "$(SERVICES_DIR)/entrypoint.sh"; \
	chmod 0644 "$(SERVICES_DIR)/supervisord-main.conf" "$(SERVICES_DIR)/sshd.conf" "$(SERVICES_DIR)/ttyd.conf" "$(SERVICES_DIR)/filebrowser.conf"; \
	[ -x "$(SERVICES_DIR)/entrypoint.sh" ] && [ -r "$(SERVICES_DIR)/supervisord-main.conf" ] || { echo "ERROR: services 文件权限就绪失败（挂载纪律）"; exit 2; }; \
	PUB=""; [ -f "$(SSH_KEY).pub" ] && PUB="$$(cat $(SSH_KEY).pub)" || true; \
	{ \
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
		echo "WORK_DIR='$$WORK_ABS'"; \
		echo "HOME_DIR='$$HOME_ABS'"; \
	} > "$(ENV_FILE)"; \
	chmod 0600 "$(ENV_FILE)"; \
	echo "[env] .env 渲染完成（同源=devbox-ssh.yaml；0600 不入库；键数 15 + 路径归一 runtime/）"

up: certs env
	@set -eu; \
	set -a; . $(ENV_FILE); set +a; \
	docker network inspect "$$NETWORK" >/dev/null 2>&1 || docker network create "$$NETWORK" >/dev/null; \
	rm -f "$(PORTS_OVR)"; \
	PORTS_OVR_ARGS=""; \
	if [ -n "$$PORTS" ]; then \
		{ echo "services:"; echo "  devbox-ssh:"; echo "    ports:"; for pair in $$PORTS; do echo "      - \"$$pair\""; done; } > "$(PORTS_OVR)"; \
		PORTS_OVR_ARGS="-f compose/docker-compose.ports.yml"; \
		echo "[up] 端口映射: $$PORTS"; \
	else \
		echo "[up] 端口: 零暴露（ports 空——容器名直连）"; \
	fi; \
	docker compose -f compose/docker-compose.yml $$PORTS_OVR_ARGS --env-file $(ENV_FILE) up -d; \
	i=0; ok=0; \
	while [ $$i -lt 90 ]; do \
		n=$$(docker exec "$$CONTAINER" supervisorctl -c $(SUPERVISOR_CONF) status 2>/dev/null | grep -cE '^(sshd|ttyd|filebrowser)[[:space:]]+RUNNING' || true); \
		[ -z "$$n" ] && n=0 || true; \
		[ "$$n" -ge 3 ] && { ok=1; break; } || true; \
		i=$$((i + 1)); sleep 1; \
	done; \
	[ "$$ok" = "1" ] || { echo "ERROR: 三服务 90s 未全部 RUNNING（make logs 排查）"; docker logs --tail 50 "$$CONTAINER" || true; exit 1; }; \
	echo "[up] devbox-ssh 就绪（sshd/ttyd/filebrowser 全 RUNNING）"; \
	echo "[up] VER 探针:"; \
	docker exec "$$CONTAINER" sh -c 'printf "  %s\n" "zsh=$$(zsh --version 2>/dev/null | head -1)" "vim=$$(vim --version 2>/dev/null | head -1)" "node=$$(node --version 2>/dev/null)" "python3=$$(python3 --version 2>&1 | head -1)" "go=$$(go version 2>/dev/null | cut -d" " -f3)" "ttyd=$$(ttyd --version 2>&1 | head -1)" "filebrowser=$$(filebrowser version 2>&1 | head -1)" "sshd=$$(sshd -V 2>&1 | head -1)"'; \
	MAP_REAL="$$(docker port "$$CONTAINER" 2>/dev/null | tr '\n' ' ' | sed 's/ *$$//')"; \
	echo "[devbox] 容器 IP: $$(docker inspect "$$CONTAINER" --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' 2>/dev/null)  登录用户: $$DEV_USER@$$CONTAINER  工作区: /work（~/work 入口）"; \
	[ -n "$$MAP_REAL" ] && echo "[devbox] 服务端口: sshd 22 | ttyd 7681 | filebrowser 8081  宿主映射: $$MAP_REAL" || echo "[devbox] 服务端口: sshd 22 | ttyd 7681 | filebrowser 8081  宿主映射: 零暴露（容器名直连）"; \
	echo "[devbox] compose 形态: 环境配置=.env（make env 同源渲染）；数据目录=runtime/（用户自管，见 README）"

down:
	@[ -f "$(ENV_FILE)" ] || { echo "ERROR: .env 缺失（先 make env）"; exit 2; }; \
	docker compose -f compose/docker-compose.yml --env-file $(ENV_FILE) down; \
	echo "[down] 容器已移除（compose 项目；runtime/ 数据目录保留——bind 不删）"

logs:
	@[ -f "$(ENV_FILE)" ] || { echo "ERROR: .env 缺失（先 make env）"; exit 2; }; \
	docker compose -f compose/docker-compose.yml --env-file $(ENV_FILE) logs -f devbox-ssh

check:
	@set -eu; \
	echo "[check 1/6] docker daemon 可达"; \
	docker info --format '  ok: server {{index .ServerVersion}}' >/dev/null; \
	echo "[check 2/6] devbox-ssh.yaml 存在"; \
	[ -f "$(CONFIG_YAML)" ] || { echo "  缺少 $(CONFIG_YAML)——make config 生成后填写"; exit 2; }; \
	echo "  ok: $(CONFIG_YAML)"; \
	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; \
	PUID_RES="$$PUID"; [ "$$PUID_RES" = "auto" ] && PUID_RES="$$(id -u)" || true; \
	PGID_RES="$$PGID"; [ "$$PGID_RES" = "auto" ] && PGID_RES="$$(id -g)" || true; \
	echo "[check 3/6] 镜像可获取: $$IMAGE"; \
	if docker image inspect "$$IMAGE" >/dev/null 2>&1; then echo "  ok: 本地已有"; \
	elif docker manifest inspect "$$IMAGE" >/dev/null 2>&1; then echo "  ok: ghcr 可拉取"; \
	else echo "  FAIL: 镜像不可获取"; exit 1; fi; \
	echo "[check 4/6] 归一参数（值唯一源=YAML，零硬编码）"; \
	echo "  ok: dev_user=$$DEV_USER PUID=$$PUID_RES PGID=$$PGID_RES work=$$WORK_DIR_RAW home_vol=$$HOME_VOL network=$$NETWORK"; \
	echo "[check 5/6] 宿主端口冲突"; \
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
	echo "[check 6/6] 运行态体检（容器在跑时）"; \
	if docker inspect "$$CONTAINER" >/dev/null 2>&1; then \
		WORK_ABS="$$(cd "$$WORK_DIR_RAW" && pwd)"; \
		if docker exec -u "$$DEV_USER" "$$CONTAINER" sh -c "touch '/work/.devbox-rw-probe' && rm -f '/work/.devbox-rw-probe'" 2>/dev/null; then \
			echo "  ok: 挂载目录宿主/容器权限一致（/work 容器内可创建可删除——硬性检测通过）"; \
		else \
			echo "  FAIL: 挂载目录容器内不可写（PUID/PGID 与宿主不一致？）"; exit 1; \
		fi; \
		docker exec "$$CONTAINER" supervisorctl -c $(SUPERVISOR_CONF) status; \
	else \
		echo "  skip: 容器未运行（make up 后重跑本目标可看运行态检测）"; \
	fi; \
	echo "[check] 全部通过"

reload:
	@set -eu; \
	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; \
	echo "[reload] supervisor reread+update 热加载: $$CONTAINER"; \
	docker exec "$$CONTAINER" supervisorctl -c $(SUPERVISOR_CONF) reread; \
	docker exec "$$CONTAINER" supervisorctl -c $(SUPERVISOR_CONF) update; \
	docker exec "$$CONTAINER" supervisorctl -c $(SUPERVISOR_CONF) status; \
	echo "[reload] 完成（结构性变更 dev_user/PUID/PGID/ports/卷挂载/image 需 make down && make up 重建）"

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
	"$(BATS)" "$(SOL_DIR)/tests/devbox-ssh.bats"
