RS_SRC="${RS_SRC:-$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)}"
export RS_SRC

rs_just_recipes() {
  just --justfile "${RS_SRC}/justfile" --working-directory "${RS_SRC}" --summary |
    tr ' ' '\n' | grep -v '::' | sed '/^$/d'
}

rs_workflow_files() {
  find "${RS_SRC}/.github/workflows" -maxdepth 1 -type f \
    \( -name '*.yaml' -o -name '*.yml' \) | sort
}

gate_job() {
  yq '.jobs | to_entries | map(select((.value.name // .key) == "gate")) | .[0].key // ""' "${RS_SRC}/.github/workflows/main.yaml"
}

job_needs() {
  yq ".jobs.\"$1\".needs // [] | ((select(tag == \"!!str\") | [.]), select(tag == \"!!seq\")) | .[]" "${RS_SRC}/.github/workflows/main.yaml"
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
