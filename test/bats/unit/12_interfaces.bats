#!/usr/bin/env bats

setup() {
  load test_helper
}

@test "ros2 pkg prefix vision_interfaces succeeds" {
  run timeout --kill-after=5 60 ros2 pkg prefix vision_interfaces
  echo "exit=${status} ${output}"
  [ "${status}" -eq 0 ]
}

@test "the installed vision_interfaces is version 0.1.0" {
  local share
  share="$(timeout --kill-after=5 60 ros2 pkg prefix --share vision_interfaces 2>/dev/null)" || { echo "vision_interfaces not found"; false; }
  run python3 -c 'import sys, xml.etree.ElementTree as E; print(E.parse(sys.argv[1]).getroot().findtext("version"))' "${share}/package.xml"
  echo "version=[${output}]"
  [ "${output}" = 0.1.0 ]
}

@test "ObjectGeometryArray and ObjectPoseArray are installed" {
  local t
  for t in ObjectGeometryArray ObjectGeometry ObjectPoseArray ObjectPose RequestHeader; do
    run timeout --kill-after=5 60 ros2 interface show "vision_interfaces/msg/${t}"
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
  prefix="$(timeout --kill-after=5 60 ros2 pkg prefix vision_interfaces 2>/dev/null)" || { echo "vision_interfaces not found"; false; }
  run find "${prefix}/share/vision_interfaces/rust" -name Cargo.toml
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]
}

@test "ros2 pkg prefix pipeline_scheduler_msgs succeeds" {
  run timeout --kill-after=5 60 ros2 pkg prefix pipeline_scheduler_msgs
  echo "exit=${status} ${output}"
  [ "${status}" -eq 0 ]
}

@test "StepCommand, StepStatus, Wiring, WiringEntry and srv Run are installed" {
  local t
  for t in msg/StepCommand msg/StepStatus msg/Wiring msg/WiringEntry srv/Run; do
    run timeout --kill-after=5 60 ros2 interface show "pipeline_scheduler_msgs/${t}"
    [ "${status}" -eq 0 ] || { echo "missing pipeline_scheduler_msgs/${t}: ${output}"; return 1; }
  done
}

@test "pipeline_scheduler_msgs: StepCommand and StepStatus have the contract's fields and constants" {
  run python3 -c '
from pipeline_scheduler_msgs.msg import StepCommand, StepStatus
c, s = StepCommand(), StepStatus()
for f in ("request_id", "step", "mode", "params", "timeout_ms"):
    assert hasattr(c, f), "StepCommand." + f
for f in ("request_id", "step", "state", "detail", "duration_ms", "stamp"):
    assert hasattr(s, f), "StepStatus." + f
assert (StepCommand.ONCE, StepCommand.CONTINUOUS, StepCommand.STOP) == (1, 2, 3)
assert (StepStatus.STARTED, StepStatus.DONE, StepStatus.FAILED,
        StepStatus.TIMEOUT, StepStatus.SKIPPED) == (1, 2, 3, 4, 5)
'
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "Rust bindings were generated for pipeline_scheduler_msgs (rosidl_generator_rs)" {
  local prefix
  prefix="$(timeout --kill-after=5 60 ros2 pkg prefix pipeline_scheduler_msgs 2>/dev/null)" || { echo "pipeline_scheduler_msgs not found"; false; }
  run find "${prefix}/share/pipeline_scheduler_msgs/rust" -name Cargo.toml
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]
}

@test "interfaces-build is on PATH in the image" {
  run command -v interfaces-build
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "the image has the interfaces install tree at /opt/interfaces/install" {
  [ -f /opt/interfaces/install/setup.bash ]
}

@test "/opt/interfaces/install has vision_interfaces and pipeline_scheduler_msgs" {
  ls /opt/interfaces/install 2>&1 || true
  [ -d /opt/interfaces/install/vision_interfaces ]
  [ -d /opt/interfaces/install/pipeline_scheduler_msgs ]
}

@test "the old /opt/interfaces_ws path is gone from the image" {
  [ ! -e /opt/interfaces_ws ]
}

@test "the test helper sources /opt/interfaces/install (on COLCON_PREFIX_PATH)" {
  echo "COLCON_PREFIX_PATH=${COLCON_PREFIX_PATH:-<unset>}"
  [[ ":${COLCON_PREFIX_PATH:-}:" == *":/opt/interfaces/install:"* ]]
}

@test "vision_interfaces and pipeline_scheduler_msgs resolve from /opt/interfaces/install" {
  local p
  for p in vision_interfaces pipeline_scheduler_msgs; do
    run timeout --kill-after=5 60 ros2 pkg prefix "${p}"
    echo "${p}: ${output}"
    [ "${output}" = "/opt/interfaces/install/${p}" ]
  done
}
