#!/usr/bin/env bats
# ros_node-rs#1 follow-up (shared image): CI publishes the `rust-base`
# stage to ghcr.io/<org>/ros_node-rs via base's publish-worker, on pushes
# to main and on tags only -- never from a pull request or merge queue
# run. Nothing is pushed by hand.

setup() {
  load test_helper
}

PUBLISH_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/publish-worker\\.ya?ml@")))'

# "<file>\t<job id>" for every job that calls base's publish-worker.
publish_jobs() {
  local f
  while IFS= read -r f; do
    yq "${PUBLISH_SEL} | .[].key" "${f}" | sed "s|^|${f}\t|"
  done < <(rs_workflow_files)
}

# Triggers (event names) of workflow <file>, one per line.
workflow_events() {
  # Parenthesised: yq binds `,` looser than `|`.
  yq '.on | ((select(tag == "!!str") | .), (select(tag == "!!seq") | .[]), (select(tag == "!!map") | keys | .[]))' "$1"
}

@test "a workflow job calls base's publish-worker" {
  run publish_jobs
  echo "publish-worker callers: ${output:-<none>}"
  [ -n "${output}" ]
}

@test "the publish job publishes the rust-base stage (with.target)" {
  run publish_jobs
  [ -n "${output}" ]
  local f job
  while IFS=$'\t' read -r f job; do
    echo "${f}: ${job}: target=$(yq ".jobs.\"${job}\".with.target // \"<default devel>\"" "${f}")"
    yq -e ".jobs.\"${job}\".with.target == \"rust-base\"" "${f}"
  done <<<"${output}"
}

@test "the published tag names rust-base (with.tag_suffix)" {
  run publish_jobs
  [ -n "${output}" ]
  local f job
  while IFS=$'\t' read -r f job; do
    echo "${f}: ${job}: tag_suffix=$(yq ".jobs.\"${job}\".with.tag_suffix // \"<empty>\"" "${f}")"
    yq -e ".jobs.\"${job}\".with.tag_suffix // \"\" | test(\"rust-base\")" "${f}"
  done <<<"${output}"
}

@test "the publish job can push packages (permissions.packages: write)" {
  run publish_jobs
  [ -n "${output}" ]
  local f job
  while IFS=$'\t' read -r f job; do
    yq -e ".jobs.\"${job}\".permissions.packages == \"write\"" "${f}"
  done <<<"${output}"
}

@test "the publish job builds BASE_IMAGE from setup.toml and both arches" {
  run publish_jobs
  [ -n "${output}" ]
  local f job want got
  want="$(yq -p toml -o yaml '[.build.args[] | select(.key == "BASE_IMAGE") | .value] | .[0] // ""' "${RS_SRC}/setup.toml")"
  while IFS=$'\t' read -r f job; do
    got="$(yq ".jobs.\"${job}\".with.build_args // \"\" | split(\"\\n\") | map(trim)
               | map(select(test(\"^BASE_IMAGE=\"))) | map(sub(\"^BASE_IMAGE=\"; \"\")) | .[]" "${f}")"
    echo "${f}: ${job}: BASE_IMAGE=${got:-<missing>} (setup.toml: ${want})"
    [ "${got}" = "${want}" ]
    yq -e ".jobs.\"${job}\".with.platforms // \"\" | split(\",\") | map(trim)
           | (any_c(. == \"linux/amd64\") and any_c(. == \"linux/arm64\"))" "${f}"
  done <<<"${output}"
}

@test "the publish job never runs for pull_request or merge_group" {
  # Either its workflow is not triggered by them at all, or the job's
  # `if:` requires a push event.
  run publish_jobs
  [ -n "${output}" ]
  local f job events cond
  while IFS=$'\t' read -r f job; do
    events="$(workflow_events "${f}")"
    cond="$(yq ".jobs.\"${job}\".if // \"\"" "${f}")"
    echo "${f}: ${job}: events=[${events//$'\n'/ }] if=[${cond}]"
    if grep -qxE 'pull_request|pull_request_target|merge_group' <<<"${events}"; then
      # the push requirement must be a top-level conjunct
      [[ "${cond}" =~ ^[[:space:]]*github\.event_name[[:space:]]*==[[:space:]]*\'push\'[[:space:]]*(\&\&|$) ]]
    fi
  done <<<"${output}"
}

@test "the publish job runs only for main or a tag" {
  # Either the workflow's push trigger is limited to main / tags, or the
  # job's `if:` requires refs/heads/main or refs/tags/.
  run publish_jobs
  [ -n "${output}" ]
  local f job cond branches
  while IFS=$'\t' read -r f job; do
    cond="$(yq ".jobs.\"${job}\".if // \"\"" "${f}")"
    branches="$(yq '.on.push.branches // [] | .[]' "${f}" 2>/dev/null || true)"
    echo "${f}: ${job}: push.branches=[${branches//$'\n'/ }] if=[${cond}]"
    if [[ "${cond}" == *"refs/heads/main"* || "${cond}" == *"refs/tags/"* ]]; then
      # a bare `a || b` would let other events through
      [[ "${cond}" != *"||"* || "${cond}" =~ ^[[:space:]]*github\.event_name[[:space:]]*==[[:space:]]*\'push\'[[:space:]]*\&\& ]]
    else
      # no ref guard on the job: the workflow itself must only push main
      [ -n "${branches}" ]
      # (a bare `! cmd` never fails a bats test)
      [ -z "$(grep -vx 'main' <<<"${branches}" || true)" ]
    fi
  done <<<"${output}"
}

@test "the publish job serialises per ref (concurrency: group has the ref, cancel-in-progress: false)" {
  # Two pushes to one ref must publish one after the other, never
  # interleaved and never cancelled half-way (a cancelled publish can
  # leave a tag pointing at a partial manifest). Job-level concurrency,
  # else the workflow's. cancel-in-progress must be stated as false.
  run publish_jobs
  [ -n "${output}" ]
  local f job scope group cancel
  while IFS=$'\t' read -r f job; do
    if yq -e ".jobs.\"${job}\" | has(\"concurrency\")" "${f}" >/dev/null 2>&1; then
      scope=".jobs.\"${job}\".concurrency"
    else
      scope=".concurrency"
    fi
    # `concurrency: <string>` is a bare group with cancel-in-progress unset.
    group="$(yq "${scope} | ((select(tag == \"!!str\") | .), (select(tag == \"!!map\") | .group // \"\"))" "${f}")"
    # tostring, not `// default`: yq's `//` also replaces a literal false.
    cancel="$(yq "${scope} | select(tag == \"!!map\") | .[\"cancel-in-progress\"] | tostring" "${f}")"
    echo "${f}: ${job}: ${scope}: group=[${group:-<none>}] cancel-in-progress=[${cancel:-<unset>}]"
    [[ "${group}" =~ github\.(ref|ref_name)([^_a-z]|$) ]]
    [ "${cancel}" = "false" ]
  done <<<"${output}"
}
