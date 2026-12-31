# per 服务 Makefile —— cloudflared（supervisorctl -c 独立 conf——单服务重启隔离；v8 零逻辑）
# reload=重启 tunnel run（token 卷内接力复用）；restart=全程序重启；check=cf-check。
SVC     := cloudflared
PROGRAM := cloudflared-run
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
	@$(CT) bash /opt/ai-infra/services/$(SVC)/cf-check.sh
