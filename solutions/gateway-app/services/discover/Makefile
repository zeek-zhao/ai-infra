# Makefile —— discover 服务操作（零逻辑一行调用；独立 socket——单服务重启隔离）
# NET_CT_NAME 覆写=B 实例同款（make -C services/discover check NET_CT_NAME=gateway-app-host）
NET_CT_NAME ?= gateway-app

.PHONY: start reload stop restart check

start:
	@docker exec $(NET_CT_NAME) supervisorctl -c /opt/ai-infra/services/discover/supervisord-discover.conf start net-discover
reload: restart
restart:
	@docker exec $(NET_CT_NAME) supervisorctl -c /opt/ai-infra/services/discover/supervisord-discover.conf restart net-discover
stop:
	@docker exec $(NET_CT_NAME) supervisorctl -c /opt/ai-infra/services/discover/supervisord-discover.conf stop net-discover
check:
	@docker exec $(NET_CT_NAME) bash /opt/ai-infra/services/discover/discover-check.sh
