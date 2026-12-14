#!/usr/bin/env bats

setup() {
  load test_helper
}

MAIN="${RS_SRC}/.github/workflows/main.yaml"
CLIPPY_ENTRY='(^|[;&|[:space:]])(\./)?script/local/lint\.sh[[:space:]]+clippy([;&|[:space:]]|$)'

@test "gate or a job it needs runs the clippy-only entry (lint.sh clippy), not on continue-on-error" {
  local j i n step found=""
  for j in $(gate_and_needed_jobs); do
    n="$(yq ".jobs.\"${j}\".steps // [] | length" "${MAIN}")"
    for ((i = 0; i < n; i++)); do
      [ "$(yq ".jobs.\"${j}\".steps[${i}].\"continue-on-error\" // false" "${MAIN}")" = true ] && continue
      step="$(yq ".jobs.\"${j}\".steps[${i}].run // \"\"" "${MAIN}")"
      if grep -Eq "${CLIPPY_ENTRY}" <<<"${step}"; then
        echo "${j}: ${step}"
        found="${j}"
      fi
    done
  done
  echo "gate and the jobs it needs: $(gate_and_needed_jobs | tr '\n' ' ')"
  [ -n "${found}" ]
}
