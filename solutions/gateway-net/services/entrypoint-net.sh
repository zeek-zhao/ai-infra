#!/bin/sh
# entrypoint-net —— 三网络服务独立 supervisord 实例引导（不放一块——单服务重启隔离）
# 每服务一 conf 一 socket（/var/run/gw/supervisor-<服务>.sock）；卷内子目录幂等预建。
mkdir -p /var/log/gw /var/run/gw /data/report \
         /data/state/tailscale /data/certs-ts /data/certs \
         /data/reports /data/cloudflared /data/logs /data/shared-conf
supervisord -c /opt/ai-infra/services/tailscale/supervisord-tailscale.conf &
supervisord -c /opt/ai-infra/services/easytier/supervisord-easytier.conf &
supervisord -c /opt/ai-infra/services/cloudflared/supervisord-cloudflared.conf &
wait
