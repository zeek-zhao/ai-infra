.PHONY: check start stop restart
check: ; bash cf-check.sh
start: ; supervisorctl -c /etc/supervisor/supervisord-net.conf start cloudflared
stop: ; supervisorctl -c /etc/supervisor/supervisord-net.conf stop cloudflared
restart: ; supervisorctl -c /etc/supervisor/supervisord-net.conf restart cloudflared
