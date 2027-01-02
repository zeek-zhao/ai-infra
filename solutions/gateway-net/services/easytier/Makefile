# per 服务 Makefile —— easytier（supervisorctl -c 独立 conf——单服务重启隔离；v8 零逻辑）
# reload=重启 easytier-core（tun 刷新）；restart=全程序重启；check=et-check（就绪判据）。
SVC     := easytier
PROGRAM := easytier-core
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
	@$(CT) bash /opt/ai-infra/services/$(SVC)/easytier-check.sh
