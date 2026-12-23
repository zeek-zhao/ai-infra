#!/bin/bash
# 自检全套（在基底容器内、契约状态翻转后执行）
set -u
cd /work

echo "\$ 全套自检（契约状态翻转后，基底容器内）"

echo "--- IMPL=sh features/run.sh all ---"
if IMPL=sh BATS_BIN=/opt/bats-core/bin/bats ./features/run.sh all >/tmp/sc-sh.log 2>&1; then
  echo "PASS: $(grep -c '^ok ' /tmp/sc-sh.log)/$(grep -cE '^(ok|not ok) ' /tmp/sc-sh.log), exit 0（场景数动态计数）"
else
  echo "FAIL: $(grep -cE '^not ok ' /tmp/sc-sh.log) not ok"
fi

echo "--- IMPL=py features/run.sh all ---"
if IMPL=py BATS_BIN=/opt/bats-core/bin/bats ./features/run.sh all >/tmp/sc-py.log 2>&1; then
  echo "PASS: $(grep -c '^ok ' /tmp/sc-py.log)/$(grep -cE '^(ok|not ok) ' /tmp/sc-py.log), exit 0（场景数动态计数）"
else
  echo "FAIL"
fi

echo "--- scripts/conformance.sh ---"
scripts/conformance.sh 2>&1 | tail -2
echo "conformance exit: ${PIPESTATUS[0]}"

echo "--- contracts/*.yaml 可解析（CI static-lint 同款）---"
python3 - <<'PYEOF'
import glob, sys
import yaml
bad = False
for f in sorted(glob.glob("contracts/*.yaml") + glob.glob("config/*.yaml")):
    try:
        yaml.safe_load(open(f, encoding="utf-8"))
        print("OK:", f)
    except Exception as e:
        print("FAIL:", f, e)
        bad = True
sys.exit(1 if bad else 0)
PYEOF
echo "yaml lint exit: $?"

echo "--- 语义码核对（代码中出现的码 ⊆ errors.yaml）---"
grep -rhoE "(CORE|DK|DEPLOY)-[A-Z]+-[0-9]{3}|CONF-001" common/core scripts features/steps 2>/dev/null | sort -u > /tmp/used-codes.txt
grep -E "^ +- code: " contracts/errors.yaml | sed 's/^ *- code: *//; s/ *$//' | sort -u > /tmp/registered-codes.txt
MISSING=$(comm -23 /tmp/used-codes.txt /tmp/registered-codes.txt)
if [ -z "$MISSING" ]; then
  echo "PASS: 代码中出现 $(wc -l < /tmp/used-codes.txt) 个语义码，全部在 errors.yaml 登记"
else
  echo "FAIL: 未登记语义码: $MISSING"
fi

echo "--- 未做的自检项（诚实记录）---"
echo "SKIP: scripts/contract-lint.sh（覆盖缺口/幽灵标签反查）未建——留待后续步骤"
echo "SKIP: CI docs 相对链接扫描与 skills frontmatter——本 PR 未改 docs/ 与 skills/，沿用主干既有绿"
echo "SKIP: 基础镜像构建（scripts/test-base-image.sh）——不属于本步范围"
