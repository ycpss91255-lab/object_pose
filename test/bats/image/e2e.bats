#!/usr/bin/env bats

load test_helper

setup_file() {
  bats_require_minimum_version 1.5.0
  local source
  source="$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/src/ros_node-rs"}}{{.Source}}{{end}}{{end}}' "${HOSTNAME}")"
  [[ "${source}" == /* && ! -e "${source}" ]]
  mkdir -p "${source}"
  tar -C "${RS_SRC}" --exclude=./.git --exclude=./target --exclude=./log -cf - . |
    tar -C "${source}" -xf -
  E2E_USER="$(stat -c %u "${RS_SRC}/.env.generated"):$(stat -c %g /var/run/docker.sock)"
  chown -R "${E2E_USER}" "${source}"
  export E2E_USER
  export E2E_REPO="${source}"
}

setup() {
  cd "${E2E_REPO}"
}

run_e2e() {
  run --separate-stderr docker exec --user "${E2E_USER}" -w "${E2E_REPO}" \
    -e HOME=/tmp -e TEST_TOOLS_IMAGE="${RS_TEST_TOOLS_IMAGE}" "$@" "${HOSTNAME}" just e2e
}

@test "e2e: reports actual, expected and tolerance for each field before PASS" {
  run_e2e
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = "E2E PASS" ]
  local field
  for field in position normal orientation StepStatus.status StepStatus.detail; do
    grep -F "${field} " <<<"${output}" |
      grep -Eq ' actual=.+ expected=.+ tolerance=.+ OK$'
  done
}

@test "e2e: a wrong expected position identifies the mismatch before FAIL" {
  local wrong="${E2E_REPO}/wrong.yaml"
  yq '.objects[0].position[0] += 1000' example/expected.yaml >"${wrong}"
  run_e2e -e E2E_EXPECTED="${wrong}"
  [ "${status}" -ne 0 ]
  [ "${lines[-1]}" = "E2E FAIL" ]
  grep -Eq 'position actual=.+ expected=.+ tolerance=.+ NG$' <<<"${output}"
}

@test "e2e: example files total less than 64 KiB" {
  [ -s example/input.yaml ]
  [ -s example/expected.yaml ]
  local bytes
  bytes="$(find example -type f -exec wc -c '{}' \; | awk '{sum += $1} END {print sum}')"
  [ "${bytes}" -lt 65536 ]
}
