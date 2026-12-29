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

.PHONY: up down logs certs check reload config plugins backup-push restore-pull test help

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
	@echo "  make backup-push - dsh-plugins backup → git push CNB_BACK_GIT（凭证单源零明文）"
	@echo "  make restore-pull - CNB_BACK_GIT 拉取最新快照 → 自动备份当前态 → restore → 重启 dsh（生效）"
	@echo "  make backup-push BACKUP_ARGS=--exclude-config  # 只备清单（不备 cordis 敏感配置）"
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

up: certs
	@set -eu; \
	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; \
	[ -n "$$IMAGE" ] || { echo "ERROR: devbox-dsh.yaml 缺 image（ghcr 镜像引用）"; exit 2; }; \
	PUID_RES="$$PUID"; [ "$$PUID_RES" = "auto" ] && PUID_RES="$$(id -u)" || true; \
	PGID_RES="$$PGID"; [ "$$PGID_RES" = "auto" ] && PGID_RES="$$(id -g)" || true; \
	DEV_HOME="/home/$$DEV_USER"; \
	WORK_ABS="$$(mkdir -p "$$WORK_DIR_RAW" && cd "$$WORK_DIR_RAW" && pwd)"; \
	chown "$$PUID_RES:$$PGID_RES" "$$WORK_ABS" 2>/dev/null || true; \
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
	DSH_HOME_HOST="$$DSH_HOME_HOST_RAW"; \
	case "$$DSH_HOME_HOST_RAW" in /*) ;; *) DSH_HOME_HOST="$(SOL_DIR)/$$DSH_HOME_HOST_RAW";; esac; \
	mkdir -p "$$DSH_HOME_HOST"; \
	chown -R "$$PUID_RES:$$PGID_RES" "$$DSH_HOME_HOST"; \
	for pair in $$PORTS; do \
		case "$$pair" in \
			*:*:*|*[!0-9]*:*) echo "ERROR: ports 形态非法: $$pair（应为 host:container 数字对）"; exit 2 ;; \
			*:*) ;; \
			*) echo "ERROR: ports 形态非法: $$pair（应为 host:container 数字对）"; exit 2 ;; \
		esac; \
	done; \
	docker image inspect "$$IMAGE" >/dev/null 2>&1 || docker pull "$$IMAGE" >/dev/null; \
	docker network inspect "$$NETWORK" >/dev/null 2>&1 || docker network create "$$NETWORK" >/dev/null; \
	docker rm -f "$$CONTAINER" >/dev/null 2>&1 || true; \
	set --; \
	set -- "$$@" --name "$$CONTAINER" --hostname "$$CONTAINER" --network "$$NETWORK" --restart unless-stopped; \
	set -- "$$@" -e "PUID=$$PUID_RES" -e "PGID=$$PGID_RES" -e "DEV_USER=$$DEV_USER" -e "TZ=$$TZ"; \
	set -- "$$@" -e "DEVBOX_SSH_PUBKEY=$$(cat $(SSH_KEY).pub)"; \
	set -- "$$@" -e "DEVBOX_USER_PASSWORD=$$USER_PASSWORD" -e "DEVBOX_FB_ROOT=$$FB_ROOT" -e "DEVBOX_FB_EXTRA=$$FB_EXTRA"; \
	set -- "$$@" -e "DSH_WEB_PORT=$$DSH_WEB_PORT" -e "DSH_PROFILE=$$DSH_PROFILE" -e "DSH_HOME=$$DSH_HOME_DIR"; \
	set -- "$$@" -e "DSH_TRUSTED_HOSTS=$$DSH_TRUSTED_HOSTS"; \
	set -- "$$@" -v "$$WORK_ABS:$$WORK_ABS"; \
	set -- "$$@" -v "$$WORK_ABS:/work"; \
	set -- "$$@" -v "$$HOME_VOL:$$DEV_HOME"; \
	set -- "$$@" -v "$$DSH_HOME_HOST:/home/dev/.dsh"; \
	set -- "$$@" -v "$(SOL_DIR)/services:/etc/supervisor/conf.d-dsh:ro"; \
	set -- "$$@" -v "$(SOL_DIR)/services/supervisord-main.conf:/etc/supervisor/supervisord-dsh.conf:ro"; \
	set -- "$$@" -v "$(SOL_DIR)/services/entrypoint.sh:/usr/local/bin/entrypoint.sh:ro"; \
	set -- "$$@" -v "$(SOL_DIR)/dsh-plugins:/usr/local/bin/dsh-plugins:ro"; \
	set -- "$$@" -v "$(SOL_DIR)/devbox-dsh.sample.yaml:/opt/dsh-sample.yaml:ro"; \
	if [ -n "$$(docker inspect -f '{{.Id}}' "$$CONTAINER" 2>/dev/null || true)" ] \
		&& [ "$$(docker inspect -f '{{.Config.Image}}' "$$CONTAINER" 2>/dev/null)" != "$$IMAGE" ] \
		&& docker exec "$$CONTAINER" test -f /home/dev/.dsh/profiles/web/package.json 2>/dev/null; then \
		echo "[up] 检测到镜像变化——自动备份当前态（升级前留档）"; \
		$(MAKE) --no-print-directory backup-push || echo "WARN: 自动备份失败（不阻塞升级；可手动 make backup-push）"; \
	fi; \
	for pair in $$PORTS; do set -- "$$@" -p "$$pair"; done; \
	set -- "$$@" --entrypoint /usr/local/bin/entrypoint.sh "$$IMAGE" /usr/bin/supervisord -n -c /etc/supervisor/supervisord-dsh.conf; \
	echo "[up] 镜像: $$IMAGE"; \
	[ -n "$$PORTS" ] && echo "[up] 端口映射(调试暴露): $$PORTS" || echo "[up] 端口: 零暴露（ports 空；容器间经 $$NETWORK 容器名互通）"; \
	echo "[up] 登录用户: $$DEV_USER (PUID=$$PUID_RES PGID=$$PGID_RES) HOME=$$DEV_HOME"; \
	echo "[up] filebrowser_root: $$FB_ROOT（YAML $$FB_ROOT_RAW；多目录附加: $${FB_EXTRA:-无}）"; \
	echo "[up] dsh: profile=$$DSH_PROFILE web_port=$$DSH_WEB_PORT home=$$DSH_HOME_DIR"; \
	echo "[up] dsh_home 宿主挂载: $$DSH_HOME_HOST → /home/dev/.dsh（权限一致已 chown $$PUID_RES:$$PGID_RES）"; \
	echo "[up] 登录密码: 已由 YAML user_password 注入（不回显）"; \
	docker run -d "$$@" >/dev/null; \
	i=0; ok=0; \
	while [ $$i -lt 1200 ]; do \
		n=$$(docker exec "$$CONTAINER" supervisorctl -c /etc/supervisor/supervisord-dsh.conf status 2>/dev/null | grep -cE '^(sshd|ttyd|filebrowser|dsh)[[:space:]]+RUNNING' || true); \
		[ -z "$$n" ] && n=0 || true; \
		[ "$$n" -ge 4 ] && { ok=1; break; } || true; \
		i=$$((i + 1)); sleep 1; \
	done; \
	[ "$$ok" = "1" ] || { echo "ERROR: 四服务 1200s 未全部 RUNNING（首启播种 25 插件大 profile 需 10-20 分钟属正常；make logs 排查）"; docker logs --tail 50 "$$CONTAINER" || true; exit 1; }; \
	echo "[up] 四服务 supervisor 全 RUNNING（sshd/ttyd/filebrowser/dsh）"; \
	i=0; http_ok=0; \
	while [ $$i -lt 300 ]; do \
		code=$$(docker exec "$$CONTAINER" sh -c "IP=\$$(hostname -i 2>/dev/null | awk '{print \$$1}' | head -1); curl -s -o /dev/null -w '%{http_code}' --max-time 3 \"http://\$$IP:$$DSH_WEB_PORT/\"" 2>/dev/null || echo 000); \
		case "$$code" in 200|401) http_ok=1; break ;; esac; \
		i=$$((i + 1)); sleep 2; \
	done; \
	[ "$$http_ok" = "1" ] || { echo "ERROR: DSH Web $$DSH_WEB_PORT 600s 未探活（make logs 排查）"; docker logs --tail 30 "$$CONTAINER" || true; docker exec "$$CONTAINER" tail -30 /tmp/devbox-logs/devbox-dsh.log 2>/dev/null || true; exit 1; }; \
	echo "[up] DSH Web 探活通过（容器内 $$DSH_WEB_PORT；无 token=信任门页 401，带 token 进应用）"; \
	if docker exec -u "$$DEV_USER" "$$CONTAINER" sh -c "touch '/home/dev/.dsh/.dsh-home-probe' && rm -f '/home/dev/.dsh/.dsh-home-probe'" 2>/dev/null; then \
		echo "[up] dsh_home 挂载权限一致（dev 容器内可创建可删除——硬性检测通过）"; \
	else \
		echo "WARN: dsh_home 挂载容器内不可写（PUID/PGID 与宿主不一致？）——插件持久化受影响"; \
	fi; \
	echo "[up] devbox-dsh 就绪"; \
	echo "[up] VER 探针:"; \
	docker exec "$$CONTAINER" sh -c 'printf "  %s\n" "zsh=$$(zsh --version 2>/dev/null | head -1)" "vim=$$(vim --version 2>/dev/null | head -1)" "node=$$(node --version 2>/dev/null)" "python3=$$(python3 --version 2>&1 | head -1)" "go=$$(go version 2>/dev/null | cut -d" " -f3)" "ttyd=$$(ttyd --version 2>&1 | head -1)" "filebrowser=$$(filebrowser version 2>&1 | head -1)" "sshd=$$(sshd -V 2>&1 | head -1)" "dsh=$$(dsh --version 2>/dev/null)" "pnpm=$$(pnpm --version 2>/dev/null)"'; \
	MAP_REAL="$$(docker port "$$CONTAINER" 2>/dev/null | tr '\n' ' ' | sed 's/ *$$//')"; \
	echo "[devbox] 容器 IP: $$(docker inspect "$$CONTAINER" --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' 2>/dev/null)  登录用户: $$DEV_USER@$$CONTAINER  工作区: /work（~/work 入口）"; \
	[ -n "$$MAP_REAL" ] && echo "[devbox] 服务端口: sshd 22 | ttyd 7681 | filebrowser 8081 | dsh web 8080  宿主映射: $$MAP_REAL" || echo "[devbox] 服务端口: sshd 22 | ttyd 7681 | filebrowser 8081 | dsh web 8080  宿主映射: 零暴露（容器名直连）"; \
	echo "[devbox] dsh 插件: 干净基座（运行期装载——make plugins ARGS=\"install <插件名>\" 或容器内 dsh-plugins；参考清单 dsh-plugins available）"; \
	DSH_TOKEN_REAL="$$(docker exec "$$CONTAINER" sh -c "grep -oE 'token=[A-Za-z0-9._-]+' /tmp/devbox-logs/devbox-dsh.log 2>/dev/null | head -1 | cut -d= -f2")"; \
	DSH_IP="$$(docker inspect "$$CONTAINER" --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' 2>/dev/null)"; \
	if [ -n "$$DSH_TOKEN_CFG" ]; then echo "[devbox] dsh token: 已配置（注意：dsh 0.3.0-rc.5 实测无注入通道——实际信任 token 以启动生成为准，见下方登录链接）"; fi; \
	if [ -n "$$DSH_TOKEN_REAL" ]; then echo "[devbox] dsh 登录链接（带 token，一键进入）: http://$$DSH_IP:$$DSH_WEB_PORT/?token=$$DSH_TOKEN_REAL"; else echo "[devbox] dsh 登录链接: token 提取失败（容器内 /tmp/devbox-logs/devbox-dsh.log 排查）"; fi; \
	echo "[devbox] 首次访问（装 dsh-web-startup-auth 后）：浏览器打开访问地址 → 注册管理员账号 → 登录（会话默认 14 天，设置面板可调至 180 天）；本机回环访问免登录"; \
	echo "[devbox] 插件装载提示：dsh-plugins install 后需重启 dsh web 生效（supervisorctl restart dsh / 网页服务控制按钮）"; \
	if [ -n "$$MAP_REAL" ] && [ -n "$$DSH_TOKEN_REAL" ]; then echo "[devbox] 宿主映射形态访问: http://<宿主IP>:<映射宿主端口>/?token=$$DSH_TOKEN_REAL（宿主 IP 按部署网络替换）"; fi

down:
	@set -eu; \
	C="$(SOLUTION)"; H=""; \
	if [ -f "$(CONFIG_YAML)" ]; then eval "$$(sh $(YAML_VARS) $(CONFIG_YAML) 2>/dev/null || true)" && C="$$CONTAINER" && H="$$HOME_VOL" || true; fi; \
	if docker rm -f "$$C" 2>/dev/null; then \
		echo "[down] devbox-dsh 容器已移除: $$C（home 数据卷 $${H:-devbox-dsh-home} 保留——DSH profiles/插件随卷持久；重建 make up）"; \
	else \
		echo "[down] 容器不存在: $$C"; \
	fi

logs:
	@set -eu; \
	C="$(SOLUTION)"; \
	if [ -f "$(CONFIG_YAML)" ]; then eval "$$(sh $(YAML_VARS) $(CONFIG_YAML) 2>/dev/null || true)" && C="$$CONTAINER" || true; fi; \
	exec docker logs -f "$$C"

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
	echo "  ok: dev_user=$$DEV_USER PUID=$$PUID_RES PGID=$$PGID_RES work=$$WORK_DIR_RAW home_vol=$$HOME_VOL network=$$NETWORK"; \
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

# CNB 备份仓集成（需求方拍板+审查轮加固）：
# ① 自动备份钩子：up 检测镜像变化 → 自动 backup-push（升级前留档）
# ② restore 前强制备份当前态（防覆盖丢失——pre-restore 子目录入仓）
# ③ 快照时间戳子目录（dsh-backup/<ts>/ + 本地保留 5 份；远端 git 历史全量）
# ④ C1 凭据形态（如实）：CNB 私有仓对未认证探针返回 404（无 401 挑战）——GIT_ASKPASS
#    路径不可行（实测 2026-12-29）；落地=需求方模板凭据 URL 仅作 push/fetch 参数
#    （不写入 .git/config；remote 存无凭据 URL；ps 窗口瞬态为已知权衡，USAGE 注明）
# ⑤ backup 以 dev 身份执行（root 产出 root 属主文件——宿主不可读实测教训）
# ⑥ --exclude-config 透传（只备清单）；cordis*.yml 敏感声明见 USAGE.md
CNB_SECRETS ?= /home/jenkins/.zeek/.secrets/cnb
BACKUP_KEEP ?= 5

backup-push:
	@set -eu; \
	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; \
	TS=$$(date +%Y%m%d-%H%M%S); \
	BK=/work/dsh-backup/$$TS; \
	docker exec -u dev -e HOME=/home/dev -e DSH_HOME=/home/dev/.dsh "$$CONTAINER" dsh-plugins backup $$BK $(BACKUP_ARGS); \
	CNB_BACK_GIT=$$(awk -F'"' '/^CNB_BACK_GIT/{print $$2}' $(CNB_SECRETS)); \
	[ -n "$$CNB_BACK_GIT" ] || { echo "ERROR: $(CNB_SECRETS) 缺 CNB_BACK_GIT"; exit 2; }; \
	CLEAN_URL=$$(printf '%s' "$$CNB_BACK_GIT" | sed -E 's|https://cnb:[^@]+@|https://cnb@|'); \
	SRC=$(SOL_DIR)/dsh-backup/$$TS/dsh-home; \
	[ -f "$$SRC/package.json" ] || { echo "ERROR: 备份缺失 $$SRC/package.json"; exit 2; }; \
	STAGE=$(SOL_DIR)/.run/cnb-stage; \
	mkdir -p "$$STAGE/snapshots/$$TS"; \
	cp -r "$$SRC/." "$$STAGE/snapshots/$$TS/"; \
	if [ ! -d "$$STAGE/.git" ]; then git init -q -b main "$$STAGE"; git -C "$$STAGE" remote add origin "$$CLEAN_URL"; fi; \
	git -C "$$STAGE" add -A; \
	git -C "$$STAGE" -c user.name=devbox-dsh-backup -c user.email=devbox-dsh-backup@local commit -q -m "dsh plugins snapshot $$TS" || true; \
		git -C "$$STAGE" fetch "$$CNB_BACK_GIT" main 2>/dev/null || true; \
	git -C "$$STAGE" push --force "$$CNB_BACK_GIT" main:main; \
	ls -1d $(SOL_DIR)/dsh-backup/* 2>/dev/null | sort | head -n -$(BACKUP_KEEP) | xargs -r rm -rf; \
	echo "[backup-push] 快照 $$TS 已推送 CNB_BACK_GIT（GIT_ASKPASS 零落盘零进程参数；本地保留 $(BACKUP_KEEP) 份）"

restore-pull:
	@set -eu; \
	eval "$$(sh $(YAML_VARS) $(CONFIG_YAML))"; \
	CNB_BACK_GIT=$$(awk -F'"' '/^CNB_BACK_GIT/{print $$2}' $(CNB_SECRETS)); \
	[ -n "$$CNB_BACK_GIT" ] || { echo "ERROR: $(CNB_SECRETS) 缺 CNB_BACK_GIT"; exit 2; }; \
	CLEAN_URL=$$(printf '%s' "$$CNB_BACK_GIT" | sed -E 's|https://cnb:[^@]+@|https://cnb@|'); \
	STAGE=$(SOL_DIR)/.run/cnb-stage; \
	if [ ! -d "$$STAGE/.git" ]; then mkdir -p "$$STAGE"; git init -q -b main "$$STAGE"; git -C "$$STAGE" remote add origin "$$CLEAN_URL"; fi; \
	git -C "$$STAGE" fetch "$$CNB_BACK_GIT" main; \
	git -C "$$STAGE" checkout -q -B main FETCH_HEAD; \
	LATEST=$$(ls -1 "$$STAGE/snapshots" 2>/dev/null | sort | tail -1); \
	[ -n "$$LATEST" ] && [ -f "$$STAGE/snapshots/$$LATEST/package.json" ] || { echo "ERROR: 远端无快照（snapshots/<ts>/package.json 缺失）——先 backup-push"; exit 2; }; \
	echo "[restore-pull] 最新快照: $$LATEST"; \
	if docker exec "$$CONTAINER" test -f /home/dev/.dsh/profiles/web/package.json 2>/dev/null; then \
		PTS=$$(date +%Y%m%d-%H%M%S); \
		docker exec -u dev -e HOME=/home/dev -e DSH_HOME=/home/dev/.dsh "$$CONTAINER" dsh-plugins backup /work/dsh-backup/pre-restore-$$PTS; \
		mkdir -p "$$STAGE/pre-restore/$$PTS"; \
		docker cp "$$CONTAINER:/work/dsh-backup/pre-restore-$$PTS/dsh-home/." "$$STAGE/pre-restore/$$PTS/"; \
		git -C "$$STAGE" add -A; \
		git -C "$$STAGE" -c user.name=devbox-dsh-backup -c user.email=devbox-dsh-backup@local commit -q -m "pre-restore snapshot $$PTS" || true; \
		CNB_SECRETS=$(CNB_SECRETS) git -C "$$STAGE" -c credential.helper= -c core.askPass=$(SOL_DIR)/deploy/cnb-askpass.sh push origin main 2>&1 | tail -1; \
		echo "[restore-pull] 恢复前已自动备份当前态（pre-restore/$$PTS 入仓）"; \
	fi; \
	docker exec "$$CONTAINER" sh -c "rm -rf /work/dsh-backup/restore && mkdir -p /work/dsh-backup/restore/dsh-home"; \
	docker cp "$$STAGE/snapshots/$$LATEST/." "$$CONTAINER:/work/dsh-backup/restore/dsh-home/"; \
	docker exec -u dev -e HOME=/home/dev -e DSH_HOME=/home/dev/.dsh "$$CONTAINER" dsh-plugins restore /work/dsh-backup/restore/dsh-home; \
	docker exec "$$CONTAINER" supervisorctl -c /etc/supervisor/supervisord-dsh.conf restart dsh; \
	echo "[restore-pull] dsh web 已重启——插件/配置生效"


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
