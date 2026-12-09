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

# --- pipeline_scheduler_msgs v0.1.1 (scheduler integration) ------------------
# Pinned in interfaces.repos next to vision_interfaces. Its package.xml
# says 0.1.0 at the tag v0.1.1 (the messages did not change between the
# tags), so the pin itself is checked in test/bats/repo/interfaces.bats;
# here: the package is installed with the contract's messages and fields.

@test "ros2 pkg prefix pipeline_scheduler_msgs succeeds" {
  run ros2 pkg prefix pipeline_scheduler_msgs
  echo "exit=${status} ${output}"
  [ "${status}" -eq 0 ]
}

@test "StepCommand, StepStatus, Wiring, WiringEntry and srv Run are installed" {
  local t
  for t in msg/StepCommand msg/StepStatus msg/Wiring msg/WiringEntry srv/Run; do
    run ros2 interface show "pipeline_scheduler_msgs/${t}"
    [ "${status}" -eq 0 ] || { echo "missing pipeline_scheduler_msgs/${t}: ${output}"; return 1; }
  done
}

@test "StepCommand and StepStatus have the contract's (v0.1.1) fields and constants" {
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
  prefix="$(ros2 pkg prefix pipeline_scheduler_msgs 2>/dev/null)" || { echo "pipeline_scheduler_msgs not found"; false; }
  run find "${prefix}/share/pipeline_scheduler_msgs/rust" -name Cargo.toml
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]
}
