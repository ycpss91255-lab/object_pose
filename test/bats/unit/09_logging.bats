#!/usr/bin/env bats
# Issue #1, second slice, step 3: log forwarding (doc/node-spec.md, "log").
#
# node_core logs with the `log` crate; node_ros::logging forwards the
# records to the node's ROS logger, so they reach /rosout. object_pose
# warns when a request yields no output (an empty ObjectGeometryArray, or
# every item failing) and publishes nothing; it logs the skipped items of a
# request that still has output (at INFO or above, naming each item); a
# good input logs no warning. The forwarder throttles per call site: at
# most one record per site per second. Inputs: test/bats/unit/pose_probe.py
# cases (node_helper.bash send_case / exchange).
#
# Each test records /rosout (rcl_interfaces/msg/Log) with
# `ros2 topic echo --no-daemon` from before the node starts, under a
# timeout, then inspects the records. Node helpers: node_helper.bash.

# rcl_interfaces/msg/Log level of WARN.
ROS_WARN=30

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 200
  ROSOUT_LOG="${BATS_TEST_TMPDIR}/rosout.yaml"
  ROSOUT_PID=""
}

teardown() {
  stop_rosout
  node_teardown
}

# Number of WARN records from object_pose.
warn_count() {
  rosout_records "${ROS_WARN}" | awk -v w="${ROS_WARN}" '$1 == w' | grep -c . || true
}

# start_rosout: record /rosout in the background (full-length strings, since
# echo cuts them at 128 characters by default; unbuffered, so the file
# is up to date while the recorder runs).
start_rosout() {
  PYTHONUNBUFFERED=1 timeout --signal=INT --kill-after=5 120 \
    ros2 topic echo --no-daemon --full-length /rosout rcl_interfaces/msg/Log \
    >"${ROSOUT_LOG}" 2>&1 3>&- &
  ROSOUT_PID=$!
  sleep 2
}

stop_rosout() {
  [[ -n "${ROSOUT_PID}" ]] || return 0
  kill -INT -- "-${ROSOUT_PID}" 2>/dev/null || kill -INT "${ROSOUT_PID}" 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "${ROSOUT_PID}" 2>/dev/null || break
    sleep 0.5
  done
  kill -KILL -- "-${ROSOUT_PID}" 2>/dev/null || true
  ROSOUT_PID=""
}

# rosout_records <min level>: the recorded /rosout messages from a logger
# whose name contains object_pose with level >= <min level>, one per line as
# "<level> <name> <msg>".
rosout_records() {
  python3 -c '
import sys, yaml
min_level = int(sys.argv[2])
for doc in open(sys.argv[1]).read().split("\n---"):
    try:
        m = yaml.safe_load(doc)
    except yaml.YAMLError:
        continue  # a record cut short by stopping the recorder
    if not isinstance(m, dict) or "level" not in m:
        continue
    if "object_pose" in str(m.get("name", "")) and int(m["level"]) >= min_level:
        print(m["level"], m.get("name"), m.get("msg"))
' "${ROSOUT_LOG}" "$1"
}

# wait_for_warn [<n>]: poll the recording (~20 s) until it holds at least
# <n> (default 1) WARN records from object_pose.
wait_for_warn() {
  for _ in $(seq 1 20); do
    [ "$(warn_count)" -ge "${1:-1}" ] && return 0
    sleep 1
  done
  return 1
}

# no_warn_failure <what>: print the recording when an expected WARN is missing.
no_warn_failure() {
  echo "no WARN record from object_pose on /rosout after $1; records >= WARN:"
  rosout_records "${ROS_WARN}"
  echo "all object_pose records:"
  rosout_records 0
  echo "recorder output (head):"
  head -n 40 "${ROSOUT_LOG}"
  false
}

@test "every item failing: nothing published, and /rosout gets a WARN from object_pose" {
  start_rosout
  start_run --params-file "$(repo_params)"
  send_case all_bad 1
  [ "${RECEIVED_COUNT}" -eq 0 ] || { echo "published: ${RECEIVED_ALL}"; false; }
  wait_for_warn || no_warn_failure "an all-failing request"
}

@test "every item failing: the WARN names each item's prompt_name and instance_id" {
  start_rosout
  start_run --params-file "$(repo_params)"
  send_case all_bad 1
  wait_for_warn || no_warn_failure "an all-failing request"
  local w
  w="$(rosout_records "${ROS_WARN}" | awk -v l="${ROS_WARN}" '$1 == l')"
  echo "WARN records: ${w}"
  # pose_probe.py all_bad: box#8 and bag#9, both with a NaN plane.
  grep -F box <<<"${w}" | grep -qw 8 || { echo "WARN does not name box / 8"; false; }
  grep -F bag <<<"${w}" | grep -qw 9 || { echo "WARN does not name bag / 9"; false; }
}

@test "an empty ObjectGeometryArray: nothing published, and /rosout gets a WARN from object_pose" {
  start_rosout
  start_run --params-file "$(repo_params)"
  send_case empty 1
  [ "${RECEIVED_COUNT}" -eq 0 ] || { echo "published: ${RECEIVED_ALL}"; false; }
  wait_for_warn || no_warn_failure "an empty request"
}

@test "a skipped item is logged (INFO or above) naming its prompt_name and instance_id" {
  start_rosout
  start_run --params-file "$(repo_params)"
  exchange mixed
  local recs
  for _ in $(seq 1 20); do
    recs="$(rosout_records 20)"
    grep -F box <<<"${recs}" | grep -qw 8 && return 0
    sleep 1
  done
  echo "no record >= INFO from object_pose naming box and 8; records >= INFO:"
  echo "${recs}"
  false
}

@test "good input: /rosout gets no WARN (or worse) from object_pose (control: an empty input does)" {
  start_rosout
  start_run --params-file "$(repo_params)"
  exchange good
  # Leave time for a (wrong) warning to arrive.
  sleep 3
  local recs
  recs="$(rosout_records "${ROS_WARN}")"
  echo "records >= WARN after a good input: [${recs}]"
  [ -z "${recs}" ] || { echo "warning for a good input"; false; }
  # Control: the recording works (an empty input does show up), so the
  # silence above is real and not a dead recorder.
  send_case empty 1
  wait_for_warn ||
    { echo "control failed: no WARN record either (recorder or forwarding broken)"; false; }
}

@test "throttle: 5 empty inputs within 1 s give one WARN; one more after > 1 s gives a second" {
  start_rosout
  start_run --params-file "$(repo_params)"
  # 5 at 10 Hz, then 1.5 s of listening so every one was processed.
  send_case empty 5 1.5
  wait_for_warn || no_warn_failure "5 empty requests"
  sleep 1
  local n
  n="$(warn_count)"
  echo "after 5 empty inputs in ~0.5 s: ${n} WARN record(s)"
  [ "${n}" -eq 1 ] || { rosout_records "${ROS_WARN}"; false; }
  # More than a second after the first warning.
  sleep 1
  send_case empty 1
  wait_for_warn 2 || true
  sleep 1
  n="$(warn_count)"
  echo "after one more empty input > 1 s later: ${n} WARN record(s)"
  [ "${n}" -eq 2 ] || { rosout_records "${ROS_WARN}"; false; }
}
