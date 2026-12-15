#!/usr/bin/env bats

OUTER_LIMIT=60

setup() {
  load test_helper
  FAKE_BIN="${BATS_TEST_TMPDIR}/fake_bin"
  FAKE_COUNT="${BATS_TEST_TMPDIR}/ros2.count"
  mkdir -p "${FAKE_BIN}"
  cat >"${FAKE_BIN}/ros2" <<'SH'
#!/usr/bin/env bash
trap '' TERM INT HUP
n=$(($(cat "${FAKE_COUNT}" 2>/dev/null || echo 0) + 1))
echo "${n}" >"${FAKE_COUNT}"
case "${FAKE_MODE}" in
  empty) exit 0 ;;
  empty_once) [[ "${n}" -le 1 ]] && exit 0 ;;
  *)
    if [[ "${FAKE_MODE}" == hang || "${n}" -le 1 ]]; then
      while :; do sleep 1; done
    fi
    ;;
esac
if [[ "$1 $2" == "topic type" ]]; then
  echo "${FAKE_TYPE}"
  exit 0
fi
case "$1" in
  node)
    printf '%s\n' "${FAKE_NODE}" '  Subscribers:' "    ${FAKE_NODE}/input/in: std_msgs/msg/String" \
      '  Publishers:' "    ${FAKE_NODE}/output/out: std_msgs/msg/String"
    ;;
  topic)
    printf '%s\n' 'Node name: object_pose' 'Node namespace: /t' 'Topic type: std_msgs/msg/String' \
      'Endpoint type: PUBLISHER' 'QoS profile:' '  Reliability: RELIABLE' '  Durability: VOLATILE'
    ;;
esac
SH
  chmod +x "${FAKE_BIN}/ros2"
  export FAKE_BIN FAKE_COUNT BATS_TEST_TMPDIR
}

extract_fn() {
  awk -v fn="$1" '
    $0 ~ "^" fn "\\(\\) \\{" { p = 1 }
    p { print }
    p && /^}$/ { p = 0 }
  ' "$2"
}

run_bounded() {
  local mode="$1" prelude="$2" call="$3"
  local script="${BATS_TEST_TMPDIR}/driver.bash"
  {
    echo "${prelude}"
    cat <<'SH'
NODE_LOG="${BATS_TEST_TMPDIR}/node.log"
PROBE_LOG="${NODE_LOG}"
: >"${NODE_LOG}"
sleep 600 3>&- &
NODE_PID=$!
PROBE_PID="${NODE_PID}"
trap 'kill "${NODE_PID}" 2>/dev/null' EXIT
export PATH="${FAKE_BIN}:${PATH}"
SH
    echo "${call}"
  } >"${script}"
  local start=${SECONDS}
  run env FAKE_MODE="${mode}" FAKE_NODE="${FAKE_NODE}" FAKE_TYPE="${FAKE_TYPE}" \
    timeout --kill-after=5 "${OUTER_LIMIT}" bash "${script}" 3>&-
  ELAPSED=$((SECONDS - start))
  echo "mode=${mode} exit=${status} elapsed=${ELAPSED}s ros2_calls=$(cat "${FAKE_COUNT}" 2>/dev/null || echo 0)"
  echo "${output}"
}

assert_not_stuck() {
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || {
    echo "helper did not return within ${OUTER_LIMIT}s (killed by the outer timeout)"
    return 1
  }
}

node_helper_prelude() {
  echo "source '${BATS_TEST_DIRNAME}/node_helper.bash'"
}

topic_override_prelude() {
  echo 'PROBE_NODE=/t/topic_probe'
  extract_fn node_topics "${BATS_TEST_DIRNAME}/05_topic_override.bats"
  extract_fn wait_for_endpoints "${BATS_TEST_DIRNAME}/05_topic_override.bats"
}

param_qos_prelude() {
  extract_fn endpoint_qos "${BATS_TEST_DIRNAME}/07_param_layers_qos.bats"
}

scheduler_step_prelude() {
  local fn
  fn="$(extract_fn wait_for_topic_type "${BATS_TEST_DIRNAME}/13_scheduler_step.bats")"
  [[ -n "${fn}" ]] || {
    echo "13_scheduler_step.bats defines no wait_for_topic_type"
    return 1
  }
  echo "${fn}"
}

@test "13_scheduler_step wait_for_topic_type: an empty type on the first query is retried until the type appears" {
  FAKE_NODE=/t/object_pose
  FAKE_TYPE=pipeline_scheduler_msgs/msg/StepCommand
  local prelude
  prelude="$(scheduler_step_prelude)" || { echo "${prelude}"; return 1; }
  run_bounded empty_once "${prelude}" 'wait_for_topic_type /s13/pipeline_scheduler/step_command'
  assert_not_stuck
  [ "${status}" -eq 0 ]
  grep -qx 'pipeline_scheduler_msgs/msg/StepCommand' <<<"${output}"
  [ "$(cat "${FAKE_COUNT}")" -ge 2 ]
}

@test "13_scheduler_step wait_for_topic_type: a ros2 that never returns a type makes it fail within the total limit" {
  FAKE_NODE=/t/object_pose
  FAKE_TYPE=pipeline_scheduler_msgs/msg/StepCommand
  local prelude
  prelude="$(scheduler_step_prelude)" || { echo "${prelude}"; return 1; }
  run_bounded empty "${prelude}" 'wait_for_topic_type /s13/pipeline_scheduler/step_command'
  assert_not_stuck
  [ "${status}" -ne 0 ]
  ! grep -qx 'pipeline_scheduler_msgs/msg/StepCommand' <<<"${output}"
}

@test "node_helper wait_for_endpoints: a ros2 that never exits makes it fail within the total limit" {
  FAKE_NODE=/t/object_pose
  run_bounded hang "$(node_helper_prelude)" 'wait_for_endpoints'
  assert_not_stuck
  [ "${status}" -ne 0 ]
}

@test "node_helper wait_for_endpoints: a ros2 call that hangs once is retried until it answers" {
  FAKE_NODE=/t/object_pose
  run_bounded once "$(node_helper_prelude)" 'wait_for_endpoints && echo "SUBS=${SUBS}" && echo "PUBS=${PUBS}"'
  assert_not_stuck
  [ "${status}" -eq 0 ]
  grep -qx 'SUBS=/t/object_pose/input/in' <<<"${output}"
  grep -qx 'PUBS=/t/object_pose/output/out' <<<"${output}"
}

@test "05_topic_override wait_for_endpoints: a ros2 that never exits makes it fail within the total limit" {
  FAKE_NODE=/t/topic_probe
  run_bounded hang "$(topic_override_prelude)" 'wait_for_endpoints'
  assert_not_stuck
  [ "${status}" -ne 0 ]
}

@test "05_topic_override wait_for_endpoints: a ros2 call that hangs once is retried until it answers" {
  FAKE_NODE=/t/topic_probe
  run_bounded once "$(topic_override_prelude)" 'wait_for_endpoints && echo "SUBS=${SUBS}" && echo "PUBS=${PUBS}"'
  assert_not_stuck
  [ "${status}" -eq 0 ]
  grep -qx 'SUBS=/t/topic_probe/input/in' <<<"${output}"
  grep -qx 'PUBS=/t/topic_probe/output/out' <<<"${output}"
}

@test "07_param_layers_qos endpoint_qos: a ros2 that never exits makes it fail within the total limit" {
  FAKE_NODE=/t/object_pose
  run_bounded hang "$(param_qos_prelude)" 'endpoint_qos /t/object_pose/output/out PUBLISHER'
  assert_not_stuck
  [ "${status}" -ne 0 ]
}

@test "07_param_layers_qos endpoint_qos: a ros2 call that hangs once is retried until it answers" {
  FAKE_NODE=/t/object_pose
  run_bounded once "$(param_qos_prelude)" 'endpoint_qos /t/object_pose/output/out PUBLISHER'
  assert_not_stuck
  [ "${status}" -eq 0 ]
  grep -qx 'RELIABLE VOLATILE' <<<"${output}"
}
