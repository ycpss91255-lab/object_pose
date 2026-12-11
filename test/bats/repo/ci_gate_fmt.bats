#!/usr/bin/env bats

setup() {
  load test_helper
}

MAIN="${RS_SRC}/.github/workflows/main.yaml"
FMT='cargo fmt --all --check'

gate_job() {
  yq '.jobs | to_entries | map(select((.value.name // .key) == "gate")) | .[0].key // ""' "${MAIN}"
}

job_needs() {
  yq ".jobs.\"$1\".needs // [] | ((select(tag == \"!!str\") | [.]), select(tag == \"!!seq\")) | .[]" "${MAIN}"
}

gate_needed_jobs() {
  local queue seen j n
  queue="$(job_needs "$(gate_job)")"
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

just_recipe_scripts() {
  local r
  for r in $(grep -oE '(^|[;&|[:space:]])just[[:space:]]+[A-Za-z0-9_-]+' <<<"$1" | awk '{print $NF}'); do
    just --justfile "${RS_SRC}/justfile" --working-directory "${RS_SRC}" --show "${r}" 2>/dev/null |
      grep -oE '(\./)?script/[A-Za-z0-9_./-]+\.sh' | sed 's#^\./##'
  done
}

runs_fmt_in_docker() {
  local body="$1" s
  if grep -qF "${FMT}" <<<"${body}" && grep -qE '\bdocker\b' <<<"${body}"; then
    return 0
  fi
  for s in $(just_recipe_scripts "${body}"); do
    [ -f "${RS_SRC}/${s}" ] || continue
    if grep -qF "${FMT}" "${RS_SRC}/${s}" && grep -qE 'rs_compose_run|\bdocker\b' "${RS_SRC}/${s}"; then
      return 0
    fi
  done
  return 1
}

@test "main.yaml has a gate job that needs at least one job" {
  local g
  g="$(gate_job)"
  echo "gate job: [${g:-<none>}]"
  [ -n "${g}" ]
  run gate_needed_jobs
  echo "jobs gate needs (transitively): ${output//$'\n'/ }"
  [ -n "${output}" ]
}

@test "a job gate needs (directly or transitively) runs '${FMT}' in Docker" {
  local j i n step found=""
  for j in $(gate_needed_jobs); do
    n="$(yq ".jobs.\"${j}\".steps // [] | length" "${MAIN}")"
    for ((i = 0; i < n; i++)); do
      step="$(yq ".jobs.\"${j}\".steps[${i}].run // \"\"" "${MAIN}")"
      if runs_fmt_in_docker "${step}"; then
        echo "${j}: runs ${FMT} in Docker via: ${step}"
        found="${j}"
      fi
    done
  done
  echo "jobs gate needs: $(gate_needed_jobs | tr '\n' ' ')"
  [ -n "${found}" ]
}
