#!/usr/bin/env bats

setup() {
  load object_pose_helper
  rt_setup
}

teardown() {
  rt_teardown
}

@test "runtime: the ROS package is installed with object_pose, node_ready, its launch file and param file" {
  local share
  share="$(rt_share)" || { echo "${share}"; return 1; }
  run timeout --kill-after=5 60 ros2 pkg executables "${PKG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -qx "${PKG} object_pose" <<<"${output}"
  grep -qx "${PKG} node_ready" <<<"${output}"
  [ -f "${share}/launch/object_pose.launch.xml" ] || { echo "missing ${share}/launch/object_pose.launch.xml"; return 1; }
  [ -f "${share}/config/object_pose.param.yaml" ] || { echo "missing ${share}/config/object_pose.param.yaml"; return 1; }
}

@test "runtime: ros2 run starts object_pose directly and it becomes ready" {
  local share
  share="$(rt_share)" || { echo "${share}"; return 1; }
  ! rt_ready "${RT_RUN_NODE}" || { echo "${RT_RUN_NODE} is ready before it was started"; return 1; }
  start_node ros2 run "${PKG}" object_pose --ros-args -r __ns:=/t --params-file "${share}/config/object_pose.param.yaml"
  rt_wait_ready "${RT_RUN_NODE}"
}

@test "runtime: ros2 launch starts object_pose from the installed launch file and it becomes ready" {
  rt_share >/dev/null || { rt_share; return 1; }
  ! rt_ready "${RT_LAUNCH_NODE}" || { echo "${RT_LAUNCH_NODE} is ready before it was launched"; return 1; }
  start_node ros2 launch "${PKG}" object_pose.launch.xml
  rt_wait_ready "${RT_LAUNCH_NODE}"
}
