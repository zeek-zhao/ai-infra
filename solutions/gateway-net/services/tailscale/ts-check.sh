#!/bin/bash
echo "── TS 连通检测 ──"
pgrep -c tailscaled > /dev/null && echo "✓ tailscaled RUNNING" || echo "✗ tailscaled 不在"
tail -1 /var/lib/tailscale/tailscaled.log 2>/dev/null || true
