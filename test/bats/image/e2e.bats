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
  for field in position normal orientation_xyzw StepStatus.status StepStatus.detail; do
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

@test "e2e: an interrupted run keeps its log under target and ends with FAIL" {
  local repo="${BATS_TEST_TMPDIR}/interrupted"
  mkdir -p "${repo}/script/local"
  cp script/local/e2e.sh script/local/_compose.sh "${repo}/script/local/"
  printf '%s\n' '#!/usr/bin/env bash' 'echo "tmpdir=${TMPDIR:-}"' 'kill -TERM "${PPID}"' \
    >"${repo}/script/build.sh"
  chmod +x "${repo}/script/build.sh"
  run "${repo}/script/local/e2e.sh"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [ "${lines[-1]}" = "E2E FAIL" ]
  grep -Fx "tmpdir=${repo}/target" <<<"${output}"
  [ -z "$(ls -A "${repo}/target")" ]
}

@test "e2e: an interrupted container run still reports its log and ends with FAIL" {
  local repo="${BATS_TEST_TMPDIR}/interrupted-run"
  mkdir -p "${repo}/script/local" "${repo}/example" "${repo}/bin"
  cp script/local/e2e.sh script/local/_compose.sh "${repo}/script/local/"
  cp example/expected.yaml "${repo}/example/"
  printf '%s\n' '#!/usr/bin/env bash' >"${repo}/script/build.sh"
  printf '%s\n' '#!/usr/bin/env bash' 'echo run-diagnostic >&2' 'kill -TERM "${PPID}"' \
    >"${repo}/bin/docker"
  chmod +x "${repo}/script/build.sh" "${repo}/bin/docker"
  PATH="${repo}/bin:${PATH}" run "${repo}/script/local/e2e.sh"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [ "${lines[-1]}" = "E2E FAIL" ]
  grep -Fx "run-diagnostic" <<<"${output}"
  [ -z "$(ls -A "${repo}/target")" ]
}

@test "e2e: example files total less than 64 KiB" {
  [ -s example/input.yaml ]
  [ -s example/expected.yaml ]
  local bytes
  bytes="$(find example -type f -exec wc -c '{}' \; | awk '{sum += $1} END {print sum}')"
  [ "${bytes}" -lt 65536 ]
}

@test "just scope ends with SCOPE PASS and its SUMMARY rows match the README scope table" {
  run --separate-stderr docker exec --user "${E2E_USER}" -w "${E2E_REPO}" \
    -e HOME=/tmp -e TEST_TOOLS_IMAGE="${RS_TEST_TOOLS_IMAGE}" "${HOSTNAME}" just scope
  echo "${stderr}"
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = "SCOPE PASS" ]
  local rows="${BATS_TEST_TMPDIR}/rows" summary="${BATS_TEST_TMPDIR}/summary"
  awk '
    /^## 適用範圍[[:space:]]*$/ { scope = 1; next }
    /^## / && scope { exit }
    scope && /^\|/ && ++row > 2 { print }
  ' README.md >"${rows}"
  [ "$(wc -l <"${rows}")" -ge 5 ]
  awk -F "|" 'NF != 8 || $7 !~ /just scope/ || $5 !~ /[^[:space:]]/ { print; exit 1 }' "${rows}"
  sed -n 's/^SUMMARY //p' <<<"${output}" >"${summary}"
  diff -u "${rows}" "${summary}"
}
