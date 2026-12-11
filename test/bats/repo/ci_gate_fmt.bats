#!/usr/bin/env bats

setup() {
  load test_helper
}

MAIN="${RS_SRC}/.github/workflows/main.yaml"
FMT_ENTRY='(^|[;&|[:space:]])(\./)?script/local/lint\.sh[[:space:]]+fmt([;&|[:space:]]|$)'

gate_job() {
  yq '.jobs | to_entries | map(select((.value.name // .key) == "gate")) | .[0].key // ""' "${MAIN}"
}

job_needs() {
  yq ".jobs.\"$1\".needs // [] | ((select(tag == \"!!str\") | [.]), select(tag == \"!!seq\")) | .[]" "${MAIN}"
}

gate_and_needed_jobs() {
  local queue seen j n
  queue="$(gate_job)"
  seen=""
  while [ -n "${queue}" ]; do
    j="$(head -n1 <<<"${queue}")"
    queue="$(tail -n +2 <<<"${queue}")"
    grep -qx "${j}" <<<"${seen}" && continue
    seen+="${j}"$'\n'
    for n in $(job_needs "${j}"); do
      queue+=$'\n'"${n}"
    done
    queue="$(sed '/^$/d' <<<"${queue}")"
  done
  sed '/^$/d' <<<"${seen}"
}

@test "main.yaml has a gate job" {
  local g
  g="$(gate_job)"
  echo "gate job: [${g:-<none>}]"
  [ -n "${g}" ]
}

@test "gate or a job it needs runs the fmt-only entry (lint.sh fmt), not on continue-on-error" {
  local j i n step found=""
  for j in $(gate_and_needed_jobs); do
    n="$(yq ".jobs.\"${j}\".steps // [] | length" "${MAIN}")"
    for ((i = 0; i < n; i++)); do
      [ "$(yq ".jobs.\"${j}\".steps[${i}].\"continue-on-error\" // false" "${MAIN}")" = true ] && continue
      step="$(yq ".jobs.\"${j}\".steps[${i}].run // \"\"" "${MAIN}")"
      if grep -Eq "${FMT_ENTRY}" <<<"${step}"; then
        echo "${j}: ${step}"
        found="${j}"
      fi
    done
  done
  echo "gate and the jobs it needs: $(gate_and_needed_jobs | tr '\n' ' ')"
  [ -n "${found}" ]
}
