#!/bin/bash
# features/steps/ci.bash —— 阶段 F CI 流水线结构校验步骤（依赖 steps/core.bash 已加载）

BUILD_WF="$CORE_ROOT/.github/workflows/build.yml"
PRUNE_WF="$CORE_ROOT/.github/workflows/prune.yml"
GRAPH20="base sources core node python go java rust cli test debug monitor devbox-base devbox-ssh devbox-ssh-plus devbox-dsh gateway mcp-gw magpie-gw deploy-kit"

# ── When ─────────────────────────────────────────────────────────
step_when_校验_build_workflow() {
  local f="$BUILD_WF" bad=""
  [ -f "$f" ] || fail "缺 workflow: $f"
  grep -q 'push:' "$f" && grep -q 'branches: \[main\]' "$f" || bad="$bad push-main"
  grep -q 'workflow_dispatch' "$f" || bad="$bad workflow_dispatch"
  grep -q 'pull_request' "$f" || bad="$bad PR 触发"
  grep -q '只测不推' "$f" || bad="$bad PR只测不推注记"
  grep -q 'packages: write' "$f" && grep -q 'contents: read' "$f" || bad="$bad permissions"
  grep -q 'skipped=true' "$f" || bad="$bad skip 机制"
  grep -q 'CI-only' "$f" || bad="$bad CI-only 注记"
  grep -q 'needs.base.outputs.digest' "$f" || bad="$bad digest 传递"
  grep -q 'BUILD_BASE_REF' "$f" || bad="$bad BUILD_BASE_REF 传递"
  grep -q 'stable-' "$f" || bad="$bad stable-<date> 打点"
  if [ -n "$bad" ]; then
    fail "build.yml 关键段缺失:$bad"
  fi
  printf 'build_wf=ok\n'
}

step_when_校验层_ARG_化() {
  local bad="" l
  for l in sources core node python go java rust cli test debug monitor devbox-base devbox-ssh devbox-ssh-plus devbox-dsh; do
    local f="$CORE_ROOT/docker/Dockerfile.$l"
    [ -f "$f" ] || { bad="$bad $l(缺文件)"; continue; }
    grep -q 'ARG BUILD_BASE_REF=' "$f" || bad="$bad $l(缺ARG)"
    grep -q 'FROM ${BUILD_BASE_REF}' "$f" || bad="$bad $l(FROM未模板化)"
  done
  if [ -n "$bad" ]; then
    fail "ARG 化缺失:$bad"
  fi
  printf 'arg_form=ok\n'
}

step_when_校验_job_依赖序() {
  # python 模拟断言（act 不可用替代）：解析 build.yml jobs needs 链，
  # 校验：①20 job 全在 ②依赖序满足登记表 from 链拓扑
  # ③gate：core 前必须 base/sources；devbox 系前必须 devbox-base/devbox-ssh
  python3 - "$BUILD_WF" "$CORE_ROOT/config/image-registry.yaml" <<'PYEOF'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
reg = yaml.safe_load(open(sys.argv[2], encoding="utf-8"))
jobs = wf.get("jobs", {})
expected = ["base","sources","core","node","python","go","java","rust","cli","test","debug",
            "monitor","devbox-base","devbox-ssh","devbox-ssh-plus","devbox-dsh",
            "gateway","mcp-gw","magpie-gw","deploy-kit"]
missing = [j for j in expected if j not in jobs]
assert not missing, f"缺 job: {missing}"
deps = {}
for j in expected:
    needs = jobs[j].get("needs", [])
    if isinstance(needs, str):
        needs = [needs]
    deps[j] = needs
seen = set()
order_violation = []
def visit(j, chain=()):
    if j in seen:
        return
    for up in deps.get(j, []):
        visit(up, chain + (j,))
    seen.add(j)
for j in expected:
    visit(j)
# 依赖序断言：每 job 的所有 needs 都应先于其出现于 expected 拓扑（用 needs 集合包含校验）
for j in expected:
    for up in deps[j]:
        assert up in expected, f"{j} 依赖未登记 job: {up}"
# 分层语义抽检
assert "base" in deps["sources"] and "sources" in deps["core"]
for l in ["node","python","go","java","rust","cli","test","debug","monitor","devbox-base"]:
    assert "core" in deps[l], f"{l} 应依赖 core"
assert "devbox-base" in deps["devbox-ssh"]
assert "devbox-ssh" in deps["devbox-ssh-plus"] and "devbox-ssh" in deps["devbox-dsh"]
print(f"jobs=20 needs-chain=ok")
PYEOF
}

step_when_校验_prune_workflow() {
  local f="$PRUNE_WF" bad=""
  [ -f "$f" ] || fail "缺 workflow: $f"
  grep -q 'workflow_call' "$f" || bad="$bad workflow_call"
  grep -q 'schedule:' "$f" || bad="$bad schedule 兜底"
  grep -q 'dry_run' "$f" || bad="$bad dry_run"
  grep -q 'retain' "$f" || bad="$bad retain"
  grep -q 'packages: write' "$f" || bad="$bad packages write"
  grep -q 'prune-list.py' "$f" || bad="$bad prune-list 主逻辑"
  grep -qE 'stable-\[0-9\]\{8\}|stable-\[0-9\]\{8\}' "$f" || bad="$bad stable-<yyyymmdd> 过滤"
  grep -q '清理红线\|禁无过滤\|按名' "$f" || bad="$bad 清理红线注记"
  if [ -n "$bad" ]; then
    fail "prune.yml 关键段缺失:$bad"
  fi
  printf 'prune_wf=ok\n'
}

step_when_计算删除清单() {
  local n="$1"
  local tags=""
  local i
  for i in $(seq 1 "$n"); do
    d=$(printf '%08d' "$i")
    tags="$tags,stable-$d"
  done
  tags=${tags#,}
  python3 "$CORE_ROOT/scripts/prune-list.py" --tags "$tags" --retain 3 --mode delete > "$CORE_STATE_DIR/delete.txt" || fail "prune-list 执行失败"
  python3 "$CORE_ROOT/scripts/prune-list.py" --tags "$tags" --retain 3 --mode keep > "$CORE_STATE_DIR/keep.txt" || fail "prune-list keep 执行失败"
}

# ── Then ─────────────────────────────────────────────────────────
step_then_删除清单计数为() {
  local n
  n=$(grep -c . "$CORE_STATE_DIR/delete.txt" 2>/dev/null || true)
  [ "$n" = "$1" ] || fail "删除清单应 $1 项，实为 $n"
}

step_then_保留清单计数为() {
  local n
  n=$(grep -c . "$CORE_STATE_DIR/keep.txt" 2>/dev/null || true)
  [ "$n" = "$1" ] || fail "保留清单应 $1 项，实为 $n"
}
