#!/usr/bin/env bats
# Issue #1, second slice, step 1: repo-level checks of the example node
# (test-tools image, repo mounted read-only). The end-to-end checks and the
# param file vs schema check run in test/bats/unit/06_example_node.bats
# (they need ROS / PyYAML + jsonschema).

setup() {
  load test_helper
}

@test "param_no_default lint: ros/ and core/ are clean" {
  cd "${RS_SRC}" || return 1
  run sh script/lint/param_no_default.sh ros core
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "ros/package.xml declares ROS package node_ros, build type ament_cargo" {
  local px="${RS_SRC}/ros/package.xml" name build_type
  [ -f "${px}" ] || { echo "missing ros/package.xml"; false; }
  name="$(yq -p xml -oy '.package.name' "${px}")"
  build_type="$(yq -p xml -oy '.package.export.build_type' "${px}")"
  echo "name=[${name}] build_type=[${build_type}]"
  [ "${name}" = node_ros ]
  [ "${build_type}" = ament_cargo ]
}
