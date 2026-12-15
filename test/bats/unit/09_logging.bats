#!/usr/bin/env bats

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

warn_count() {
  rosout_records "${ROS_WARN}" | awk -v w="${ROS_WARN}" '$1 == w' | grep -c . || true
}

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

wait_for_warn() {
  for _ in $(seq 1 20); do
    [ "$(warn_count)" -ge "${1:-1}" ] && return 0
    sleep 1
  done
  return 1
}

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
  sleep 3
  local recs
  recs="$(rosout_records "${ROS_WARN}")"
  echo "records >= WARN after a good input: [${recs}]"
  [ -z "${recs}" ] || { echo "warning for a good input"; false; }
  send_case empty 1
  wait_for_warn ||
    { echo "control failed: no WARN record either (recorder or forwarding broken)"; false; }
}

@test "throttle: 5 empty inputs within 1 s give one WARN; one more after > 1 s gives a second" {
  start_rosout
  start_run --params-file "$(repo_params)"
  send_case empty 5 1.5
  wait_for_warn || no_warn_failure "5 empty requests"
  sleep 1
  local n
  n="$(warn_count)"
  echo "after 5 empty inputs in ~0.5 s: ${n} WARN record(s)"
  [ "${n}" -eq 1 ] || { rosout_records "${ROS_WARN}"; false; }
  sleep 1
  send_case empty 1
  wait_for_warn 2 || true
  sleep 1
  n="$(warn_count)"
  echo "after one more empty input > 1 s later: ${n} WARN record(s)"
  [ "${n}" -eq 2 ] || { rosout_records "${ROS_WARN}"; false; }
}

@test "NearSingular produces one throttled WARN naming both poses, angles and threshold on /rosout" {
  export ROS_DOMAIN_ID=229
  start_rosout
  start_run --params-file "$(repo_params)" -p orientation.method:=shortest_arc \
    -p orientation.min_singular_angle_deg:=40.0
  send_case near_pair 5 1.5
  wait_for_warn || no_warn_failure "5 near-singular requests"
  local w
  w="$(rosout_records "${ROS_WARN}")"
  echo "${w}"
  [ "$(warn_count)" -eq 1 ]
  expect_singular_marker "${w}" cup 7 0 40
  expect_singular_marker "${w}" tilt 1 36.87 40
  [ "${RECEIVED_COUNT}" -eq 5 ]
}

@test "NearSingular emits no WARN at zero threshold" {
  export ROS_DOMAIN_ID=230
  start_rosout
  start_run --params-file "$(repo_params)" -p orientation.method:=shortest_arc \
    -p orientation.min_singular_angle_deg:=0.0
  exchange good
  sleep 1
  [ "$(warn_count)" -eq 0 ]
  send_case empty 1
  wait_for_warn || no_warn_failure "recorder control"
}
