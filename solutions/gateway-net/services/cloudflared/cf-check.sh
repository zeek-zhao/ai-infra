#!/bin/bash
echo "── CF 连通检测 ──"
pgrep -fc cloudflared > /dev/null && echo "✓ cloudflared RUNNING" || echo "⏭ cloudflared 凭据待补"
