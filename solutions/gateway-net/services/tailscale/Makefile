# per 服务 Makefile —— tailscale（supervisorctl -c 独立 conf——单服务重启隔离；v8 零逻辑）
# reload=刷新本服务输出（setup 重跑——卷内产物恒最新）；restart=全程序重启；check=ts-check。
SVC     := tailscale
PROGRAM := tailscale-setup
CONF    := /opt/ai-infra/services/$(SVC)/supervisord-$(SVC).conf
CT      := docker exec gateway-net

.PHONY: start reload stop restart check

start:
	@$(CT) supervisord -c $(CONF)

reload:
	@$(CT) supervisorctl -c $(CONF) restart $(PROGRAM)

stop:
	@$(CT) supervisorctl -c $(CONF) shutdown

restart:
	@$(CT) supervisorctl -c $(CONF) restart all

check:
	@$(CT) bash /opt/ai-infra/services/$(SVC)/ts-check.sh
