#!/usr/bin/env bats
# cf-check 下沉测试——语法/探针项/子路径覆写/夹具运行（token 在位断言+无进程如实不就绪）

@test "cf-check.sh 语法合规（bash -n）" {
  bash -n "${BATS_TEST_DIRNAME}/../cf-check.sh"
}

@test "cf-check.sh 三探针项齐备（token/进程/公网域名）" {
  f="${BATS_TEST_DIRNAME}/../cf-check.sh"
  grep -q 'tunnel-token' "$f"
  grep -q 'pgrep' "$f"
  grep -q 'public' "$f"
}

@test "cf-check.sh 子路径 env 可覆写（测试下沉口径）" {
  grep -q 'CF_CREDS_DIR:-' "${BATS_TEST_DIRNAME}/../cf-check.sh"
  grep -q 'NET_REPORT_DIR:-' "${BATS_TEST_DIRNAME}/../cf-check.sh"
}

@test "cf-check.sh 夹具运行（token 在位 ✓ + 无 run 进程如实不就绪）" {
  d="${BATS_TEST_DIRNAME}/fixtures"
  out=$(CF_CREDS_DIR="$d" NET_REPORT_DIR="$d" bash "${BATS_TEST_DIRNAME}/../cf-check.sh" || true)
  echo "$out" | grep -q 'run token 在位'
  echo "$out" | grep -q 'run 进程'
}
