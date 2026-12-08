#!/usr/bin/env bats
# object_pose#1: the devel image provides vision_interfaces v0.1.0 (pinned
# in interfaces.repos, built from source in the colcon workspace), with the
# messages object_pose uses, for Rust (rosidl_generator_rs, through
# ros-env) and Python (the specs' topic driver pose_probe.py).

setup() {
  load test_helper
}

@test "ros2 pkg prefix vision_interfaces succeeds" {
  run ros2 pkg prefix vision_interfaces
  echo "exit=${status} ${output}"
  [ "${status}" -eq 0 ]
}

@test "the installed vision_interfaces is version 0.1.0" {
  local share
  share="$(ros2 pkg prefix --share vision_interfaces 2>/dev/null)" || { echo "vision_interfaces not found"; false; }
  run python3 -c 'import sys, xml.etree.ElementTree as E; print(E.parse(sys.argv[1]).getroot().findtext("version"))' "${share}/package.xml"
  echo "version=[${output}]"
  [ "${output}" = 0.1.0 ]
}

@test "ObjectGeometryArray and ObjectPoseArray are installed" {
  local t
  for t in ObjectGeometryArray ObjectGeometry ObjectPoseArray ObjectPose RequestHeader; do
    run ros2 interface show "vision_interfaces/msg/${t}"
    [ "${status}" -eq 0 ] || { echo "missing vision_interfaces/msg/${t}: ${output}"; return 1; }
  done
}

@test "Python bindings import (used by pose_probe.py)" {
  run python3 -c 'from vision_interfaces.msg import ObjectGeometryArray, ObjectPoseArray'
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "Rust bindings were generated for vision_interfaces (rosidl_generator_rs)" {
  local prefix
  prefix="$(ros2 pkg prefix vision_interfaces 2>/dev/null)" || { echo "vision_interfaces not found"; false; }
  run find "${prefix}/share/vision_interfaces/rust" -name Cargo.toml
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]
}
