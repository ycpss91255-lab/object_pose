#!/usr/bin/env bats

ST_STARTED=1
ST_DONE=2
ST_FAILED=3

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 20
  SCHED_NODE=/s13/pipeline_scheduler
  SCHED_STEP=pose_s13
}

teardown() {
  node_teardown
}

start_sched_run() {
  start_run --params-file "$(repo_params)" \
    -p "scheduler.node:=${SCHED_NODE}" -p "scheduler.step:=${SCHED_STEP}" "$@"
}

states_of() {
  statuses_of "$1" | awk '{ print $1 }' | paste -sd' '
}

detail_of() {
  python3 -c '
import json, sys
for line in open(sys.argv[1]):
    s = json.loads(line)
    if s["request_id"] == sys.argv[2] and s["state"] == int(sys.argv[3]):
        print(s["detail"])
        break
' "${STATUS_FILE}" "$1" "$2"
}

wait_for_topic_type() {
  local type="" deadline=$((SECONDS + 30))
  while ((SECONDS < deadline)); do
    if ! kill -0 "${NODE_PID}" 2>/dev/null; then
      echo "node exited early" >&2
      cat "${NODE_LOG}" >&2
      return 1
    fi
    type="$(timeout --kill-after=2 10 ros2 topic type --no-daemon "$1" 2>/dev/null)" || true
    if [[ -n "${type}" ]]; then
      echo "${type}"
      return 0
    fi
    sleep 1
  done
  echo "timed out waiting for the type of $1" >&2
  return 1
}

expect_states() {
  local got
  got="$(states_of "$1")"
  echo "StepStatus states of $1: [${got}] want [$2]"
  echo "records:"
  cat "${STATUS_FILE}"
  [ "${got}" = "$2" ]
}

@test "the node subscribes <scheduler.node>/step_command and /wiring, publishes /step_status" {
  start_sched_run
  wait_for_endpoints
  local info subs pubs
  info="$(timeout --kill-after=5 60 ros2 node info --no-daemon --spin-time 1 "${NODE}" 2>/dev/null)"
  subs="$(node_topics_all Subscribers "${info}")"
  pubs="$(node_topics_all Publishers "${info}")"
  echo "subscribers: ${subs//$'\n'/ }"
  echo "publishers:  ${pubs//$'\n'/ }"
  grep -qx "${SCHED_NODE}/step_command" <<<"${subs}"
  grep -qx "${SCHED_NODE}/wiring" <<<"${subs}"
  grep -qx "${SCHED_NODE}/step_status" <<<"${pubs}"
}

@test "step_command, step_status, wiring carry the pipeline_scheduler_msgs types" {
  start_sched_run
  wait_for_endpoints
  local t
  for t in step_command:StepCommand step_status:StepStatus wiring:Wiring; do
    run wait_for_topic_type "${SCHED_NODE}/${t%%:*}"
    echo "${SCHED_NODE}/${t%%:*}: [${output}]"
    [ "${output}" = "pipeline_scheduler_msgs/msg/${t#*:}" ] || return 1
  done
}

@test "ONCE + the paired ObjectGeometryArray (every item good): ObjectPoseArray, then DONE with an empty detail" {
  start_sched_run
  exchange good
  check_received '
assert m["header"]["request_id"] == "req-1", m["header"]
assert [(p["prompt_name"], p["instance_id"]) for p in poses] == [("cup", 7)], poses
'
  expect_states req-1 "${ST_STARTED} ${ST_DONE}"
  run detail_of req-1 "${ST_DONE}"
  echo "DONE detail=[${output}]"
  [ -z "${output}" ]
}

@test "StepStatus carries the request_id and the node's step (scheduler.step)" {
  start_sched_run
  exchange good
  run python3 -c '
import json, sys
recs = [json.loads(l) for l in open(sys.argv[1])]
mine = [r for r in recs if r["request_id"] == "req-1"]
assert mine, recs
assert all(r["step"] == sys.argv[2] for r in mine), mine
' "${STATUS_FILE}" "${SCHED_STEP}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "ONCE with a skipped item: ObjectPoseArray of the good item, DONE whose detail lists the skipped item" {
  start_sched_run
  exchange mixed
  check_received '
assert [(p["prompt_name"], p["instance_id"]) for p in poses] == [("cup", 7)], poses
'
  expect_states req-1 "${ST_STARTED} ${ST_DONE}"
  local d
  d="$(detail_of req-1 "${ST_DONE}")"
  echo "DONE detail=[${d}]"
  grep -qF box <<<"${d}" || { echo "detail does not name box"; false; }
  grep -qw 8 <<<"${d}" || { echo "detail does not name instance 8"; false; }
  grep -qF DegenerateNormal <<<"${d}" || { echo "detail does not give the error"; false; }
  ! grep -qF cup <<<"${d}" || { echo "detail names the good item cup"; false; }
}

@test "ONCE, every item failing: nothing published, FAILED whose detail lists every failed item" {
  start_sched_run
  send_case all_bad 1
  [ "${RECEIVED_COUNT}" -eq 0 ] || { echo "published: ${RECEIVED_ALL}"; false; }
  expect_states req-1 "${ST_STARTED} ${ST_FAILED}"
  local d
  d="$(detail_of req-1 "${ST_FAILED}")"
  echo "FAILED detail=[${d}]"
  grep -qF "all 2 items failed" <<<"${d}" || { echo "detail does not give the reason"; false; }
  grep -F box <<<"${d}" | grep -qw 8 || { echo "detail does not name box / 8"; false; }
  grep -F bag <<<"${d}" | grep -qw 9 || { echo "detail does not name bag / 9"; false; }
  grep -qF DegenerateNormal <<<"${d}" || { echo "detail does not give the error"; false; }
}

@test "ONCE, an empty ObjectGeometryArray: nothing published, FAILED with reason no items" {
  start_sched_run
  send_case empty 1
  [ "${RECEIVED_COUNT}" -eq 0 ] || { echo "published: ${RECEIVED_ALL}"; false; }
  expect_states req-1 "${ST_STARTED} ${ST_FAILED}"
  local d
  d="$(detail_of req-1 "${ST_FAILED}")"
  echo "FAILED detail=[${d}]"
  grep -qF "no items" <<<"${d}"
}

@test "three requests: each ends DONE on its own and gets its own ObjectPoseArray" {
  start_sched_run
  send_case good 3
  [ "${RECEIVED_COUNT}" -eq 3 ] || { echo "${RECEIVED_ALL}"; false; }
  run python3 -c '
import json, sys
ids = sorted(json.loads(l)["header"]["request_id"] for l in sys.argv[1].splitlines() if l)
assert ids == ["req-1", "req-2", "req-3"], ids
' "${RECEIVED_ALL}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  local r
  for r in req-1 req-2 req-3; do
    expect_states "${r}" "${ST_STARTED} ${ST_DONE}" || return 1
  done
}

@test "a ONCE for another step: no StepStatus and nothing published" {
  start_sched_run
  send_case good 1 3 --command-step not_this_step
  [ "${RECEIVED_COUNT}" -eq 0 ] || { echo "published: ${RECEIVED_ALL}"; false; }
  [ ! -s "${STATUS_FILE}" ] || { echo "status records:"; cat "${STATUS_FILE}"; false; }
}

@test "an ObjectGeometryArray without a StepCommand: nothing published" {
  start_sched_run
  send_case good 3 3 --no-command
  [ "${RECEIVED_COUNT}" -eq 0 ] || { echo "published: ${RECEIVED_ALL}"; false; }
}

@test "control: the same requests with commands are published (the two tests above are not vacuous)" {
  start_sched_run
  send_case good 1
  [ "${RECEIVED_COUNT}" -eq 1 ]
}

run_without() {
  local params f="${BATS_TEST_TMPDIR}/no_${1//./_}.param.yaml"
  params="$(repo_params)"
  python3 -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
node = d["/**"]["ros__parameters"]
keys = sys.argv[3].split(".")
path = [node]
for k in keys[:-1]:
    path.append(path[-1][k])
del path[-1][keys[-1]]
# An emptied parent map (scheduler.wiring) goes too: rcl rejects a param
# file with an empty map.
for i in range(len(keys) - 1, 0, -1):
    if path[i]:
        break
    del path[i - 1][keys[i - 1]]
yaml.safe_dump(d, open(sys.argv[2], "w"))
' "${params}" "${f}" "$1"
  run timeout --signal=INT --kill-after=5 30 ros2 run node_ros object_pose \
    --ros-args -r __ns:=/t --params-file "${f}"
}

run_with() {
  run timeout --signal=INT --kill-after=5 30 ros2 run node_ros object_pose \
    --ros-args -r __ns:=/t --params-file "$(repo_params)" "$@"
}

exits_naming() {
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -ne 0 ] || return 1
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "node did not exit by itself"; return 1; }
  grep -qF "$1" <<<"${output}" || { echo "log does not name $1"; return 1; }
}

@test "a param file without a scheduler.* parameter: node fails naming it" {
  require_build
  local n
  for n in scheduler.step scheduler.node scheduler.wiring.enabled scheduler.input_buffer; do
    run_without "${n}"
    exits_naming "${n}" || { echo "(without ${n})"; return 1; }
  done
}

@test "-p scheduler.node that is not an absolute name: node fails naming scheduler.node" {
  require_build
  local v
  for v in pipeline_scheduler /s13/pipeline_scheduler/; do
    run_with -p "scheduler.node:=${v}"
    exits_naming scheduler.node || { echo "(scheduler.node ${v})"; return 1; }
  done
}

@test "-p scheduler.input_buffer:=0: node fails naming scheduler.input_buffer" {
  require_build
  run_with -p scheduler.input_buffer:=0
  exits_naming scheduler.input_buffer
}

@test "NearSingular publishes every pose and reports DONE with each angle below the override" {
  export ROS_DOMAIN_ID=226
  start_sched_run -p orientation.method:=shortest_arc -p orientation.min_singular_angle_deg:=40.0
  send_case near_pair 1
  expect_states req-1 "${ST_STARTED} ${ST_DONE}"
  [ "${RECEIVED_COUNT}" -eq 1 ]
  RECEIVED="${RECEIVED_ALL}"
  check_received '
assert [(p["prompt_name"], p["instance_id"]) for p in poses] == [("cup", 7), ("tilt", 1)], poses
for p, n in zip(poses, [[0, 0, -1], [0.6, 0, -0.8]]):
    assert close(p["normal"], n) and close(rot_z(p["orientation"]), n), p
'
  local d
  d="$(detail_of req-1 "${ST_DONE}")"
  expect_singular_marker "${d}" cup 7 0 40
  expect_singular_marker "${d}" tilt 1 36.87 40
  [[ "${d}" != *skipped* ]]
}

@test "NearSingular and skipped items both appear in DONE detail alongside a safe pose" {
  export ROS_DOMAIN_ID=227
  start_sched_run -p orientation.method:=shortest_arc
  exchange near_mixed
  expect_states req-1 "${ST_STARTED} ${ST_DONE}"
  local d
  d="$(detail_of req-1 "${ST_DONE}")"
  expect_singular_marker "${d}" cup 7 0 12
  grep -F 'skipped:' <<<"${d}" | grep -F 'prompt_name=box instance_id=8 (DegenerateNormal)'
  [[ "${d}" != *tilt* ]]
  check_received '
assert [(p["prompt_name"], p["instance_id"]) for p in poses] == [("cup", 7), ("tilt", 1)], poses
'
}

@test "NearSingular marking is disabled at zero even on the singular axis" {
  export ROS_DOMAIN_ID=228
  start_sched_run -p orientation.method:=shortest_arc -p orientation.min_singular_angle_deg:=0.0
  exchange good
  expect_states req-1 "${ST_STARTED} ${ST_DONE}"
  [ -z "$(detail_of req-1 "${ST_DONE}")" ]
  check_received '
assert [(p["prompt_name"], p["instance_id"]) for p in poses] == [("cup", 7)], poses
'
}
