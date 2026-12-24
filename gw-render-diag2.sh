#!/bin/bash
# gw-render-diag2.log —— 批 4 收口：gw_render GATEWAY_MCP 路由接线诊断留档
set -eu
cd /work
export CORE_STATE_DIR=/tmp/gw-diag-rabc
rm -rf $CORE_STATE_DIR
mkdir -p $CORE_STATE_DIR

# GATEWAY_MCP=on 声明渲染（answers-mcp 已含 GATEWAY_MCP=on）
GW_TLS_CERT=/etc/gateway/certs/gateway.crt GW_TLS_KEY=/etc/gateway/certs/gateway.key
export GW_TLS_CERT GW_TLS_KEY
/bin/sh common/gateway/cli.sh gw_render_entries \
  --config /home/jenkins/.zeek/infra/batch2-gw-deploy/deploy-root/.state/render/declaration.1.env \
  --out /tmp/diag-rabc-GMCP.caddyfile \
  --services-out /tmp/diag-rabc-svc.yaml \
  --components-out /tmp/diag-rabc-comp.env \
  --certs /home/jenkins/.zeek/infra/batch2-gw-deploy/deploy-root/certs >/dev/null 2>&1
echo "G+MCP 渲染 rc=$?"
grep -c "/mcp/" /tmp/diag-rabc-GMCP.caddyfile || echo 0
grep -E 'https://|handle /mcp' /tmp/diag-rabc-GMCP.caddyfile | head -5

# G+D（默认关）渲染
/bin/sh common/gateway/cli.sh gw_render_entries \
  --config /home/jenkins/.zeek/infra/batch2-gw-deploy/deploy-root/.state/render/declaration.1.env \
  --out /tmp/diag-rabc-GD.caddyfile \
  --services-out /tmp/diag-rabc-svc2.yaml \
  --components-out /tmp/diag-rabc-comp2.env \
  --certs /home/jenkins/.zeek/infra/batch2-gw-deploy/deploy-root/certs >/dev/null 2>&1
echo "G+D 渲染 rc=$?"
echo "G+D /mcp/ 计数（应 0）: $(grep -c '/mcp/' /tmp/diag-rabc-GD.caddyfile || true)"
echo "G+D ttyd/selfcheck 在位: $(grep -cE 'ttyd|selfcheck' /tmp/diag-rabc-GD.caddyfile || true)"
