#!/usr/bin/env bats
# object_pose#1: the template's example node and repo name become
# object_pose (template README, "從範本建立 node repo"). Test-tools image,
# repo mounted read-only. The colcon build / install / ros2 run checks of
# the new names are in test/bats/unit/06_example_node.bats.

setup() {
  load test_helper
  MAIN="${RS_SRC}/.github/workflows/main.yaml"
}

BUILD_WORKER_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/build-worker\\.ya?ml@")))'
RELEASE_WORKER_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/release-worker\\.ya?ml@")))'
PUBLISH_WORKER_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/publish-worker\\.ya?ml@")))'

# --- setup.toml ----------------------------------------------------------------

@test "setup.toml: the first image rule is string:object_pose" {
  run yq -p toml -oy '.image.rules[0].rule' "${RS_SRC}/setup.toml"
  echo "first image rule=[${output}]"
  [ "${output}" = "string:object_pose" ]
}

@test "setup.toml: no image rule names ros_node-rs" {
  run yq -p toml -oy '.image.rules[].rule' "${RS_SRC}/setup.toml"
  echo "${output}"
  [ -z "$(grep -F ros_node-rs <<<"${output}" || true)" ]
}

# --- CI workflow -----------------------------------------------------------------

@test "main.yaml: every build-worker call has image_name object_pose" {
  local jobs job n=0
  jobs="$(yq "${BUILD_WORKER_SEL} | .[].key" "${MAIN}")"
  for job in ${jobs}; do
    n=$((n + 1))
    echo "${job}: image_name=$(yq ".jobs.\"${job}\".with.image_name // \"<missing>\"" "${MAIN}")"
    yq -e ".jobs.\"${job}\".with.image_name == \"object_pose\"" "${MAIN}"
  done
  [ "${n}" -gt 0 ]
}

@test "main.yaml: every release-worker call has archive_name_prefix object_pose" {
  local jobs job n=0
  jobs="$(yq "${RELEASE_WORKER_SEL} | .[].key" "${MAIN}")"
  for job in ${jobs}; do
    n=$((n + 1))
    echo "${job}: archive_name_prefix=$(yq ".jobs.\"${job}\".with.archive_name_prefix // \"<missing>\"" "${MAIN}")"
    yq -e ".jobs.\"${job}\".with.archive_name_prefix == \"object_pose\"" "${MAIN}"
  done
  [ "${n}" -gt 0 ]
}

@test "no workflow publishes the shared rust-base image (no publish-rust-base, no publish-worker call)" {
  local f out
  while IFS= read -r f; do
    out="$(yq "(.jobs | has(\"publish-rust-base\")), (${PUBLISH_WORKER_SEL} | length)" "${f}")"
    echo "${f}: has publish-rust-base / publish-worker calls: ${out//$'\n'/ }"
    [ "${out}" = $'false\n0' ]
  done < <(rs_workflow_files)
}

@test "no workflow mentions ros_node-rs as an image or archive name" {
  local f hits
  while IFS= read -r f; do
    hits="$(yq '.. | select(tag == "!!map") | (.image_name, .archive_name_prefix) | select(. != null)' "${f}" | grep -F ros_node-rs || true)"
    echo "${f}: ${hits:-<none>}"
    [ -z "${hits}" ]
  done < <(rs_workflow_files)
}

# --- ros/ package ----------------------------------------------------------------

@test "ros/Cargo.toml: the node's bin target is named object_pose (no ros_node)" {
  run yq -p toml -oy '.bin[].name' "${RS_SRC}/ros/Cargo.toml"
  echo "bin targets: ${output//$'\n'/ }"
  grep -qx object_pose <<<"${output}"
  [ -z "$(grep -x ros_node <<<"${output}" || true)" ]
}

@test "ros/share/config/object_pose.param.yaml is a symlink to ../../../config/object_pose.param.yaml" {
  local l="${RS_SRC}/ros/share/config/object_pose.param.yaml"
  [ -L "${l}" ] || { echo "not a symlink: ros/share/config/object_pose.param.yaml"; false; }
  echo "-> $(readlink "${l}")"
  [ "$(readlink "${l}")" = "../../../config/object_pose.param.yaml" ]
}

@test "ros/share/config has no ros_node.param.yaml" {
  [ ! -e "${RS_SRC}/ros/share/config/ros_node.param.yaml" ] && [ ! -L "${RS_SRC}/ros/share/config/ros_node.param.yaml" ]
}

# --- launch file -----------------------------------------------------------------

@test "launch/object_pose.launch.xml runs exec/name object_pose with the object_pose param file" {
  local lf="${RS_SRC}/launch/object_pose.launch.xml"
  [ -f "${lf}" ] || { echo "missing launch/object_pose.launch.xml"; false; }
  run yq -p xml -oy '[.launch.node[] | (.["+@exec"] + " " + .["+@name"])] | unique | .[]' "${lf}"
  echo "exec name: ${output}"
  [ "${output}" = "object_pose object_pose" ]
  grep -qF 'config/object_pose.param.yaml' "${lf}"
  [ -z "$(grep -F ros_node "${lf}" || true)" ]
}
