.PHONY: check start stop restart
check: ; bash ts-check.sh
start: ; supervisorctl -c /etc/supervisor/supervisord-net.conf start tailscaled
stop: ; supervisorctl -c /etc/supervisor/supervisord-net.conf stop tailscaled
restart: ; supervisorctl -c /etc/supervisor/supervisord-net.conf restart tailscaled
