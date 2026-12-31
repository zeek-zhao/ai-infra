#!/usr/bin/env bats
# et-check 下沉测试——语法/toml 匹配链/就绪判据离线行为（夹具 toml 零真实组网参数）

@test "et-check.sh 语法合规（bash -n）" {
  bash -n "${BATS_TEST_DIRNAME}/../easytier-check.sh"
}

@test "et-check.sh 从 toml 匹配 dev_name/ipv4（夹具 et0/10.126.126.10——零写死证明）" {
  out=$(EASYTIER_TOML="${BATS_TEST_DIRNAME}/fixtures/selftest.toml" bash "${BATS_TEST_DIRNAME}/../easytier-check.sh" || true)
  echo "$out" | grep -q 'dev_name=et0'
  echo "$out" | grep -q 'ipv4=10.126.126.10'
}

@test "et-check.sh 无 tun 时如实判不就绪（rc>0 不静默放行）" {
  run env EASYTIER_TOML="${BATS_TEST_DIRNAME}/fixtures/selftest.toml" bash "${BATS_TEST_DIRNAME}/../easytier-check.sh"
  [ "$status" -gt 0 ]
}
