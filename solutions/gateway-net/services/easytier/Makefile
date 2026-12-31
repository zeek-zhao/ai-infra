.PHONY: check start stop restart
check: ; bash easytier-check.sh
start: ; supervisorctl -c /etc/supervisor/supervisord-net.conf start easytier
stop: ; supervisorctl -c /etc/supervisor/supervisord-net.conf stop easytier
restart: ; supervisorctl -c /etc/supervisor/supervisord-net.conf restart easytier
