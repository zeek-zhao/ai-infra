#!/usr/bin/env bats
# ts-check 下沉测试——语法/探针项/子路径可覆写/夹具 json 提取（离线断言，零真实凭据）

@test "ts-check.sh 语法合规（bash -n）" {
  bash -n "${BATS_TEST_DIRNAME}/../ts-check.sh"
}

@test "ts-check.sh 四探针项齐备（状态/IPv4/MagicDNS/证书）" {
  f="${BATS_TEST_DIRNAME}/../ts-check.sh"
  grep -q 'status --json' "$f"
  grep -q 'ip -4' "$f"
  grep -q 'dns_name' "$f"
  grep -q 'ts.crt' "$f"
}

@test "ts-check.sh 报告/证书子路径 env 可覆写（测试下沉口径）" {
  f="${BATS_TEST_DIRNAME}/../ts-check.sh"
  grep -q 'NET_REPORT_DIR:-' "$f"
  grep -q 'TS_CERT_DIR:-' "$f"
}

@test "ts-check.sh 夹具 json 提取 MagicDNS 域名（TS_NAME=ts-gw 走精确匹配路径）" {
  out=$(TS_NAME=ts-gw NET_REPORT_DIR="${BATS_TEST_DIRNAME}/fixtures" TS_CERT_DIR="${BATS_TEST_DIRNAME}/fixtures" bash "${BATS_TEST_DIRNAME}/../ts-check.sh" || true)
  echo "$out" | grep -q 'MagicDNS 域名=ts-gw.test.ts.net（精确匹配）'
}

@test "ts-check.sh MagicDNS 变体名如实判红（撞名零漏报）" {
  out=$(NET_REPORT_DIR="${BATS_TEST_DIRNAME}/fixtures" TS_CERT_DIR="${BATS_TEST_DIRNAME}/fixtures" bash "${BATS_TEST_DIRNAME}/../ts-check.sh" || true)
  echo "$out" | grep -q '变体'
}
