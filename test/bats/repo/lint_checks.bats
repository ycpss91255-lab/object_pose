#!/usr/bin/env bats

setup() {
  load test_helper
  LINT_REPO="${BATS_TEST_TMPDIR}/repo"
  mkdir -p "${LINT_REPO}/script/local" "${BATS_TEST_TMPDIR}/bin"
  cp "${RS_SRC}/script/local/lint.sh" "${RS_SRC}/script/local/_compose.sh" \
    "${LINT_REPO}/script/local/"
  printf '#!/usr/bin/env bash\necho "build.sh $*" >>"%s"\n' \
    "${BATS_TEST_TMPDIR}/build.log" >"${LINT_REPO}/script/build.sh"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >>"%s"\n' \
    "${BATS_TEST_TMPDIR}/docker.log" >"${BATS_TEST_TMPDIR}/bin/docker"
  chmod +x "${LINT_REPO}/script/build.sh" "${BATS_TEST_TMPDIR}/bin/docker"
}

rs_lint_run() {
  PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" "${LINT_REPO}/script/local/lint.sh" "$@"
}

rs_lint_docker_log() {
  cat "${BATS_TEST_TMPDIR}/docker.log" 2>/dev/null || true
}

rs_lint_build_log() {
  cat "${BATS_TEST_TMPDIR}/build.log" 2>/dev/null || true
}

@test "lint.sh fmt runs cargo fmt --all --check in the devel image" {
  run rs_lint_run fmt
  echo "${output}"
  echo "build: $(rs_lint_build_log)"
  echo "docker: $(rs_lint_docker_log)"
  [ "${status}" -eq 0 ]
  rs_lint_build_log | grep -qx 'build.sh devel'
  rs_lint_docker_log | grep -qx devel
  rs_lint_docker_log | grep -q 'cargo fmt --all --check'
}

@test "lint.sh fmt does not run clippy" {
  run rs_lint_run fmt
  echo "${output}"
  echo "docker: $(rs_lint_docker_log)"
  [ "${status}" -eq 0 ]
  [ -s "${BATS_TEST_TMPDIR}/docker.log" ]
  run grep -c clippy "${BATS_TEST_TMPDIR}/docker.log"
  [ "${output}" = 0 ]
}

@test "lint.sh clippy runs cargo clippy in the devel image" {
  run rs_lint_run clippy
  echo "${output}"
  echo "build: $(rs_lint_build_log)"
  echo "docker: $(rs_lint_docker_log)"
  [ "${status}" -eq 0 ]
  rs_lint_build_log | grep -qx 'build.sh devel'
  rs_lint_docker_log | grep -qx devel
  rs_lint_docker_log | grep -q 'cargo clippy --workspace --all-targets --locked -- -D warnings'
}

@test "lint.sh clippy does not run fmt" {
  run rs_lint_run clippy
  echo "${output}"
  echo "docker: $(rs_lint_docker_log)"
  [ "${status}" -eq 0 ]
  [ -s "${BATS_TEST_TMPDIR}/docker.log" ]
  run grep -c 'cargo fmt' "${BATS_TEST_TMPDIR}/docker.log"
  [ "${output}" = 0 ]
}

@test "lint.sh with no argument (just lint) still runs fmt and clippy" {
  run rs_lint_run
  echo "${output}"
  echo "docker: $(rs_lint_docker_log)"
  [ "${status}" -eq 0 ]
  rs_lint_docker_log | grep -qx devel
  rs_lint_docker_log | grep -q 'cargo fmt --all --check'
  rs_lint_docker_log | grep -q 'cargo clippy --workspace --all-targets --locked -- -D warnings'
}

@test "lint.sh with any other argument exits 2 and runs nothing" {
  local arg
  for arg in --clippy --fmt x fmt-clippy; do
    run rs_lint_run "${arg}"
    echo "lint.sh ${arg}: status=${status} output=${output}"
    [ "${status}" -eq 2 ]
  done
  echo "build: $(rs_lint_build_log)"
  echo "docker: $(rs_lint_docker_log)"
  [ ! -s "${BATS_TEST_TMPDIR}/build.log" ]
  [ ! -s "${BATS_TEST_TMPDIR}/docker.log" ]
}

@test "cargo fmt is defined only in lint.sh, not in a workflow" {
  local f
  while IFS= read -r f; do
    echo "checking ${f}"
    run grep -c 'cargo fmt' "${f}"
    [ "${output}" = 0 ]
  done < <(rs_workflow_files)
  [ "$(grep -c 'cargo fmt --all --check' "${RS_SRC}/script/local/lint.sh")" -eq 1 ]
}

@test "cargo clippy is defined only in lint.sh, not in a workflow" {
  local f
  while IFS= read -r f; do
    echo "checking ${f}"
    run grep -c 'cargo clippy' "${f}"
    [ "${output}" = 0 ]
  done < <(rs_workflow_files)
  [ "$(grep -c 'cargo clippy --workspace --all-targets --locked -- -D warnings' "${RS_SRC}/script/local/lint.sh")" -eq 1 ]
}
