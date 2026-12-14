#!/usr/bin/env bats

setup() {
  load test_helper
  ROOT_TOML="${RS_SRC}/Cargo.toml"
  ROS_TOML="${RS_SRC}/ros/Cargo.toml"
  LOCK="${RS_SRC}/Cargo.lock"
}

dep_spec() {
  local ros
  ros="$(yq -p toml -oj '.dependencies.pipeline_scheduler_step // null' "${ROS_TOML}")"
  if [[ "$(yq -p json -r '.workspace // false' <<<"${ros}")" == true ]]; then
    yq -p toml -oj '.workspace.dependencies.pipeline_scheduler_step // null' "${ROOT_TOML}"
  else
    echo "${ros}"
  fi
}

@test "node_ros depends on pipeline_scheduler_step" {
  run yq -p toml -oy '.dependencies | has("pipeline_scheduler_step")' "${ROS_TOML}"
  echo "${output}"
  [ "${output}" = true ]
}

@test "pipeline_scheduler_step comes from git ycpss91255-lab/pipeline_scheduler" {
  local spec url
  spec="$(dep_spec)"
  echo "spec: ${spec}"
  url="$(yq -p json -r '.git // ""' <<<"${spec}")"
  [[ "${url}" =~ ^https://github\.com/ycpss91255-lab/pipeline_scheduler(\.git)?$ ]]
}

@test "pipeline_scheduler_step is pinned to tag v0.2.0-rc2 (no branch, rev, path or version)" {
  local spec
  spec="$(dep_spec)"
  echo "spec: ${spec}"
  [ "$(yq -p json -r '.tag // ""' <<<"${spec}")" = v0.2.0-rc2 ]
  [ "$(yq -p json -r '[.branch, .rev, .path, .version] | map(select(. != null)) | length' <<<"${spec}")" = 0 ]
}

@test "Cargo.lock has pipeline_scheduler_step from the git tag v0.2.0-rc2" {
  run yq -p toml -oy -r '.package[] | select(.name == "pipeline_scheduler_step") | .source' "${LOCK}"
  echo "source=[${output}]"
  [[ "${output}" =~ ^git\+https://github\.com/ycpss91255-lab/pipeline_scheduler(\.git)?\?tag=v0\.2\.0-rc2#[0-9a-f]{40}$ ]]
}

@test "Cargo.lock: node_ros depends on pipeline_scheduler_step" {
  run yq -p toml -oy -r '.package[] | select(.name == "node_ros") | .dependencies[]' "${LOCK}"
  echo "node_ros deps: ${output//$'\n'/ }"
  grep -q '^pipeline_scheduler_step' <<<"${output}"
}
