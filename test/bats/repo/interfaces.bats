#!/usr/bin/env bats
# object_pose#1: vision_interfaces is pinned to tag v0.1.0 and provided as
# source in the colcon workspace (template README, "介面套件"). The pin is
# a vcstool file at the repo root, interfaces.repos; the ROS package
# node_ros depends on vision_interfaces. Test-tools image, repo mounted
# read-only. The installed package is checked in
# test/bats/unit/12_interfaces.bats.

setup() {
  load test_helper
  REPOS="${RS_SRC}/interfaces.repos"
}

require_repos() {
  [ -f "${REPOS}" ] || { echo "missing interfaces.repos"; return 1; }
}

@test "interfaces.repos exists and parses as YAML with a repositories map" {
  require_repos
  yq -e '.repositories | tag == "!!map"' "${REPOS}"
}

@test "interfaces.repos: vision_interfaces is a git repository of ycpss91255-lab/vision_interfaces" {
  require_repos
  local type url
  type="$(yq '.repositories.vision_interfaces.type // ""' "${REPOS}")"
  url="$(yq '.repositories.vision_interfaces.url // ""' "${REPOS}")"
  echo "type=[${type}] url=[${url}]"
  [ "${type}" = git ]
  [[ "${url}" =~ ^https://github\.com/ycpss91255-lab/vision_interfaces(\.git)?$ ]]
}

@test "interfaces.repos: vision_interfaces version is the tag v0.1.0" {
  require_repos
  run yq '.repositories.vision_interfaces.version // ""' "${REPOS}"
  echo "version=[${output}]"
  [ "${output}" = v0.1.0 ]
}

@test "ros/package.xml has <depend>vision_interfaces</depend>" {
  run yq -p xml -oy '[.package.depend] | flatten | .[]' "${RS_SRC}/ros/package.xml"
  echo "depends: ${output//$'\n'/ }"
  grep -qx vision_interfaces <<<"${output}"
}

# --- pipeline_scheduler_msgs (scheduler integration) -------------------------
# The messages of the pipeline_scheduler contract (StepCommand, StepStatus,
# Wiring) come from pipeline_scheduler_msgs at the tag v0.1.1, pinned next
# to vision_interfaces (the template will standardise this, ros_node-rs#9).

@test "interfaces.repos: pipeline_scheduler_msgs is a git repository of ycpss91255-lab/pipeline_scheduler" {
  require_repos
  local type url
  type="$(yq '.repositories.pipeline_scheduler_msgs.type // ""' "${REPOS}")"
  url="$(yq '.repositories.pipeline_scheduler_msgs.url // ""' "${REPOS}")"
  echo "type=[${type}] url=[${url}]"
  [ "${type}" = git ]
  [[ "${url}" =~ ^https://github\.com/ycpss91255-lab/pipeline_scheduler(\.git)?$ ]]
}

@test "interfaces.repos: pipeline_scheduler_msgs version is the tag v0.1.1" {
  require_repos
  run yq '.repositories.pipeline_scheduler_msgs.version // ""' "${REPOS}"
  echo "version=[${output}]"
  [ "${output}" = v0.1.1 ]
}

@test "interfaces.repos: vision_interfaces is still pinned (both entries present)" {
  require_repos
  run yq '.repositories | keys | sort | join(" ")' "${REPOS}"
  echo "repositories: ${output}"
  [ "${output}" = "pipeline_scheduler_msgs vision_interfaces" ]
}

@test "ros/package.xml has <depend>pipeline_scheduler_msgs</depend>" {
  run yq -p xml -oy '[.package.depend] | flatten | .[]' "${RS_SRC}/ros/package.xml"
  echo "depends: ${output//$'\n'/ }"
  grep -qx pipeline_scheduler_msgs <<<"${output}"
}
