#!/bin/bash
echo "── ET 连通检测 ──"
pgrep -c easytier-core > /dev/null && echo "✓ easytier-core RUNNING" || echo "✗ easytier-core 不在"
cat /proc/net/dev | grep tun0 && echo "✓ tun0 在位" || echo "✗ tun0 不在"
