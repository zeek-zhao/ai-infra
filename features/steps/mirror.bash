#!/bin/bash
# features/steps/mirror.bash —— mirror 入库/流水线结构校验步骤（依赖 steps/core.bash 已加载）

MIRROR18="jenkins jenkinsfile-runner caddy gerrit jira confluence ldap ldapadmin nexus3 mysql nginx tomcat opengrok portainer cgit gitweb dnsmasq magpie"
MIRROR_DIR="$CORE_ROOT/docker"
MIRROR_WF="$CORE_ROOT/.github/workflows/mirror-sync.yml"

# ── When ─────────────────────────────────────────────────────────
step_when_校验_mirror_stub() {
  local missing="" bad="" n=0 d f
  for d in $MIRROR18; do
    f="$MIRROR_DIR/Dockerfile.mirror.$d"
    n=$((n + 1))
    [ -f "$f" ] || { missing="$missing $d"; continue; }
    grep -q '^FROM ' "$f" || bad="$bad $d(FROM)"
    grep -q 'org.opencontainers.image.source=' "$f" || bad="$bad $d(source-label)"
    grep -q 'upstream-digest=' "$f" || bad="$bad $d(upstream-digest)"
    grep -q 'sync-date=' "$f" || bad="$bad $d(sync-date)"
    grep -qE '^(RUN|COPY)' "$f" && bad="$bad $d(含RUN/COPY——stub 应无构建指令)"
  done
  [ "$n" = 18 ] || fail "mirror stub 应 18 份，实为 $n"
  if [ -n "$missing$bad" ]; then
    fail "stub 结构违规：缺:$missing 违规:$bad"
  fi
  printf 'mirror_stub=18\n'
}

step_when_校验_mirror_workflow() {
  local f="$MIRROR_WF" bad=""
  [ -f "$f" ] || fail "缺 workflow: $f"
  grep -q 'cron: "20 2 \* \* \*"' "$f" || bad="$bad cron(W8 nightly)"
  grep -q 'workflow_dispatch' "$f" || bad="$bad workflow_dispatch"
  grep -q "inputs:" "$f" && grep -q "mirror:" "$f" || bad="$bad inputs.mirror(单件过滤)"
  grep -q 'secrets.GITHUB_TOKEN' "$f" || bad="$bad GITHUB_TOKEN 登录"
  grep -q 'contents: write' "$f" && grep -q 'packages: write' "$f" || bad="$bad permissions"
  grep -q 'concurrency:' "$f" || bad="$bad concurrency(防重叠)"
  grep -q 'crane version' "$f" || bad="$bad crane 安装与版本"
  grep -q 'v0.20.3' "$f" || bad="$bad crane 版本登记"
  grep -q 'mirror-sync-run.py' "$f" || bad="$bad 主逻辑脚本引用"
  grep -q 'continue-on-error' "$f" || bad="$bad 失败件隔离"
  grep -q '登记表无变更（幂等）' "$f" || bad="$bad 幂等回写"
  grep -q '变更才提交' "$f" || bad="$bad 变更才提交"
  if [ -n "$bad" ]; then
    fail "workflow 关键段缺失:$bad"
  fi
  printf 'workflow=ok\n'
}

step_when_校验_mirror_登记() {
  local names count homepage_note
  names=$(python3 - "$CORE_ROOT/config/image-registry.yaml" <<'PYEOF'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print(",".join(i["name"] for i in doc["mirrors"]["items"]))
PYEOF
)
  count=$(printf '%s' "$names" | awk -F',' '{print NF}')
  [ "$count" = 18 ] || fail "登记表 mirrors 应 18 件，实为 $count：$names"
  homepage_note=$(grep -c 'homepage' "$CORE_ROOT/config/image-registry.yaml")
  grep -q 'mirror.homepage' "$CORE_ROOT/config/image-registry.yaml" \
    && fail "mirror.homepage 应已撤销（移入 gateway）" || true
  grep -q 'homepage_note\|已移入 gateway' "$CORE_ROOT/config/image-registry.yaml" \
    || fail "登记表缺 homepage 撤销注记"
  printf 'mirror_registered=18 homepage_revoked=%s\n' "$homepage_note"
}
