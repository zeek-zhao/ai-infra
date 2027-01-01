# Makefile —— caddy 服务操作（零逻辑一行调用；独立 socket——单服务重启隔离）
# NET_CT_NAME 覆写=B 实例同款（make -C services/caddy check NET_CT_NAME=gateway-app-host）
NET_CT_NAME ?= gateway-app

.PHONY: start reload stop restart check

start:
	@docker exec $(NET_CT_NAME) supervisorctl -c /opt/ai-infra/services/caddy/supervisord-caddy.conf start caddy
reload: restart
restart:
	@docker exec $(NET_CT_NAME) supervisorctl -c /opt/ai-infra/services/caddy/supervisord-caddy.conf restart caddy
stop:
	@docker exec $(NET_CT_NAME) supervisorctl -c /opt/ai-infra/services/caddy/supervisord-caddy.conf stop caddy
check:
	@docker exec $(NET_CT_NAME) bash /opt/ai-infra/services/caddy/caddy-check.sh
