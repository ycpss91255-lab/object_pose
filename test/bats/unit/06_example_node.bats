#!/usr/bin/env bats
# object_pose#1: the node `object_pose`, end to end (renamed from the
# template's example node ros_node).
#
# Structure under test (set by the repo lead):
#   - node `object_pose`: the bin target of the ros crate (ros/src/main.rs,
#     Cargo package node_ros). It subscribes ~/input/geometry and publishes
#     ~/output/pose; the processing lives in node_core. Every parameter
#     (e.g. min_points) is mandatory, with no default in code.
#   - ROS package node_ros: ros/package.xml, built with colcon
#     (colcon-ros-cargo), runnable as `ros2 run node_ros object_pose`.
#   - config/object_pose.param.yaml, schema/object_pose.schema.json and
#     launch/object_pose.launch.xml live at the repo root and are installed to
#     share/node_ros/{config,schema,launch}/ (how is up to the
#     implementation; only the result is checked).
#
# Build, node start/stop and topic helpers: node_helper.bash (the repo is
# colcon-built once per container run from a writable copy; each node test
# has its own ROS_DOMAIN_ID and stops the node in teardown).

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 140
}

teardown() {
  node_teardown
}

# --- build and install -------------------------------------------------------

@test "colcon builds the repo: ROS package node_ros with executable object_pose" {
  require_build
  run ros2 pkg executables node_ros
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -qx 'node_ros object_pose' <<<"${output}"
}

@test "object_pose is the bin target of the ros crate (ros/src/main.rs)" {
  local meta
  meta="$(rs_cargo_metadata)"
  python3 -c '
import json, os, sys
meta = json.load(sys.stdin)
want = os.path.realpath(os.path.join(sys.argv[1], "ros", "src", "main.rs"))
for p in meta["packages"]:
    if p["name"] != "node_ros":
        continue
    for t in p["targets"]:
        if t["name"] == "object_pose" and "bin" in t["kind"]:
            got = os.path.realpath(t["src_path"])
            if got != want:
                sys.exit("object_pose bin src_path %s, want %s" % (got, want))
            sys.exit(0)
    sys.exit("node_ros has no bin target object_pose: %s"
             % [(t["name"], t["kind"]) for t in p["targets"]])
sys.exit("no package node_ros")
' "$(rs_stage_src)" <<<"${meta}"
}

@test "config, schema and launch files are installed to share/node_ros" {
  require_build
  local share f
  share="$(share_dir)"
  echo "share=${share}"
  for f in config/object_pose.param.yaml schema/object_pose.schema.json launch/object_pose.launch.xml; do
    [[ -f "${share}/${f}" ]] || { echo "missing ${share}/${f}"; return 1; }
    cmp -s "${share}/${f}" "${RS_SRC}/${f}" || { echo "${f} differs from the repo copy"; return 1; }
  done
}

# --- running node ------------------------------------------------------------

@test "ros2 launch (namespace /t): /t/object_pose subscribes input/geometry, publishes output/pose" {
  start_launch
  wait_for_endpoints
  echo "subscribers: ${SUBS}"
  echo "publishers:  ${PUBS}"
  [ "${SUBS}" = "${IN_TOPIC}" ]
  [ "${PUBS}" = "${OUT_TOPIC}" ]
}

@test "ros2 launch: output is the input with the repo param file's prefix" {
  local prefix
  prefix="$(prefix_in "${RS_SRC}/config/object_pose.param.yaml")"
  [ -n "${prefix}" ] || { echo "repo param file has an empty processing.prefix"; false; }
  start_launch
  roundtrip hello
  echo "prefix=[${prefix}] received=[${RECEIVED}]"
  [ "${RECEIVED}" = "${prefix}hello" ]
}

@test "ros2 run with -p processing.prefix:=X overrides the param file" {
  local params
  params="$(repo_params)"
  start_run --params-file "${params}" -p processing.prefix:=X
  roundtrip hello
  echo "received=[${RECEIVED}]"
  [ "${RECEIVED}" = "Xhello" ]
}

@test "ros2 run without a param file: exits non-zero and logs a missing parameter" {
  require_build
  local params names
  params="$(repo_params)"
  # Every parameter the repo file sets (dotted names); the log must name one.
  names="$(python3 -c '
import sys, yaml
def walk(d, pre):
    for k, v in d.items():
        if isinstance(v, dict):
            yield from walk(v, pre + k + ".")
        else:
            yield pre + k
for n in walk(yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"], ""):
    print(n)
' "${params}")"
  run timeout --signal=INT --kill-after=5 30 ros2 run node_ros object_pose --ros-args -r __ns:=/t
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "node did not exit by itself (timeout: exit ${status})"; false; }
  grep -qFf <(printf '%s\n' "${names}") <<<"${output}" ||
    { echo "log names none of: ${names}"; false; }
}

@test "ros2 run with a param file lacking min_points: fails naming it" {
  require_build
  local params partial="${BATS_TEST_TMPDIR}/partial.param.yaml"
  params="$(repo_params)"
  python3 -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
del d["/**"]["ros__parameters"]["min_points"]
yaml.safe_dump(d, open(sys.argv[2], "w"))
' "${params}" "${partial}"
  run timeout --signal=INT --kill-after=5 30 ros2 run node_ros object_pose \
    --ros-args -r __ns:=/t --params-file "${partial}"
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "node did not exit by itself (timeout: exit ${status})"; false; }
  grep -qF 'min_points' <<<"${output}"
}

# --- repo param file vs schema (gate) -----------------------------------------
# In this suite, not test/bats/repo: param_schema.sh needs PyYAML and
# jsonschema, which the devel-test image has and the test-tools image lacks.

@test "repo root has config/object_pose.param.yaml and schema/object_pose.schema.json" {
  [ -f "${RS_SRC}/config/object_pose.param.yaml" ] || { echo "missing config/object_pose.param.yaml"; false; }
  [ -f "${RS_SRC}/schema/object_pose.schema.json" ] || { echo "missing schema/object_pose.schema.json"; false; }
}

@test "param_schema.sh --repo . passes on the repo root" {
  [ -f "${RS_SRC}/config/object_pose.param.yaml" ] || { echo "missing config/object_pose.param.yaml"; false; }
  cd "${RS_SRC}"
  run script/lint/param_schema.sh --repo .
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}
