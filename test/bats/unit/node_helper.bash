NODE=/t/object_pose
IN_TOPIC=/t/object_pose/input/geometry
OUT_TOPIC=/t/object_pose/output/pose
NODE_WS="${RS_WS}/node_ws"
NODE_SRC="${RS_WS}/node_src"

RS_PLANTED_CONFIG=(config/shell/x config/shell/extra.param.yaml config/notes.txt)

node_setup() {
  if [[ -f "${NODE_WS}/install/setup.bash" ]]; then
    # shellcheck disable=SC1091
    source "${NODE_WS}/install/setup.bash"
  fi
  NODE_LOG="${BATS_TEST_TMPDIR}/node.log"
  NODE_PID=""
  PUB_PID=""
  SCHED_NODE="$(repo_sched_param node)"
  SCHED_STEP="$(repo_sched_param step)"
  STATUS_FILE="${BATS_TEST_TMPDIR}/step_status.jsonl"
  : >"${STATUS_FILE}"
  PROBE_RUNS=0
  LAST_PREFIX=req
  export ROS_DOMAIN_ID=$(($1 + BATS_TEST_NUMBER))
  export ROS_LOCALHOST_ONLY=1
}

repo_sched_param() {
  python3 -c '
import sys, yaml
p = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
print(p.get("scheduler", {}).get(sys.argv[2], ""))
' "${RS_SRC}/config/object_pose.param.yaml" "$1" 2>/dev/null || true
}

node_teardown() {
  local pid
  for pid in "${PUB_PID}" "${NODE_PID}"; do
    [[ -n "${pid}" ]] || continue
    kill -INT -- "-${pid}" 2>/dev/null || kill -INT "${pid}" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "${pid}" 2>/dev/null || break
      sleep 0.5
    done
    kill -KILL -- "-${pid}" 2>/dev/null || kill -KILL "${pid}" 2>/dev/null || true
  done
  wait 2>/dev/null || true
  timeout --kill-after=5 30 ros2 daemon stop >/dev/null 2>&1 || true
}

rs_node_build_once() {
  local ws="${NODE_WS}"
  if [[ ! -f "${ws}/build.status" ]]; then
    local src="${NODE_SRC}" rc=0 f
    rm -rf "${src}"
    mkdir -p "${src}" "${ws}"
    cp -a "${RS_SRC}/." "${src}/"
    rm -rf "${src}/target"
    for f in "${RS_PLANTED_CONFIG[@]}"; do
      mkdir -p "$(dirname "${src}/${f}")"
      echo "planted by the spec: must not be installed" >"${src}/${f}"
    done
    (
      cd "${ws}" &&
        COLCON_LOG_PATH="${ws}/log" colcon build \
          --base-paths "${src}" \
          --packages-up-to node_ros \
          --build-base "${ws}/build" \
          --install-base "${ws}/install" \
          --event-handlers console_direct+
    ) >"${ws}/build.log" 2>&1 || rc=$?
    echo "${rc}" >"${ws}/build.status"
  fi
}

require_build() {
  if [[ "$(cat "${NODE_WS}/build.status")" != "0" ]]; then
    echo "colcon build of node_ros failed:"
    tail -n 60 "${NODE_WS}/build.log"
    return 1
  fi
  [[ -f "${NODE_WS}/install/setup.bash" ]] || { echo "no install/setup.bash"; return 1; }
}

share_dir() {
  timeout --kill-after=5 60 ros2 pkg prefix --share node_ros 2>/dev/null
}

repo_params() {
  local f
  f="$(share_dir)/config/object_pose.param.yaml"
  [[ -f "${f}" ]] || { echo "not installed: ${f}" >&2; return 1; }
  echo "${f}"
}

start_node() {
  timeout --signal=INT --kill-after=5 120 "$@" >"${NODE_LOG}" 2>&1 3>&- &
  NODE_PID=$!
}

start_launch() {
  require_build || return 1
  local wrapper="${BATS_TEST_TMPDIR}/wrap.launch.xml" a args=""
  for a in "$@"; do
    args+="      <arg name=\"${a%%:=*}\" value=\"${a#*:=}\"/>"$'\n'
  done
  cat >"${wrapper}" <<XML
<launch>
  <group>
    <push-ros-namespace namespace="t"/>
    <include file="\$(find-pkg-share node_ros)/launch/object_pose.launch.xml">
${args}    </include>
  </group>
</launch>
XML
  start_node ros2 launch "${wrapper}"
}

start_run() {
  require_build || return 1
  start_node ros2 run node_ros object_pose --ros-args -r __ns:=/t "$@"
}

node_topics_all() {
  local section="$1" info="$2"
  awk -v want="  ${section}:" '
    /^  [A-Z][A-Za-z ]*:$/ { insec = ($0 == want); next }
    insec && /^    \// { sub(/^ +/, ""); sub(/:.*/, ""); print }
  ' <<<"${info}" | sort
}

node_topics() {
  node_topics_all "$@" | grep -vxE '/parameter_events|/rosout' |
    { if [[ -n "${SCHED_NODE}" ]]; then grep -vF "${SCHED_NODE}/"; else cat; fi; } || true
}

dump_node_log() {
  echo "node log:"
  cat "${NODE_LOG}"
}

wait_for_endpoints() {
  local info="" deadline=$((SECONDS + 30))
  SUBS="" PUBS=""
  while ((SECONDS < deadline)); do
    if ! kill -0 "${NODE_PID}" 2>/dev/null; then
      echo "node exited early"
      dump_node_log
      return 1
    fi
    info="$(timeout --kill-after=2 10 ros2 node info --no-daemon --spin-time 1 "${NODE}" 2>/dev/null)" || true
    SUBS="$(node_topics Subscribers "${info}")"
    PUBS="$(node_topics Publishers "${info}")"
    [[ -n "${SUBS}" && -n "${PUBS}" ]] && return 0
    sleep 1
  done
  echo "timed out waiting for ${NODE} endpoints; last info:"
  echo "${info}"
  dump_node_log
  return 1
}

PROBE="${BATS_TEST_DIRNAME}/pose_probe.py"

next_prefix() {
  PROBE_RUNS=$((PROBE_RUNS + 1))
  LAST_PREFIX=req
  [[ "${PROBE_RUNS}" -eq 1 ]] || LAST_PREFIX="req${PROBE_RUNS}"
}

probe() {
  [[ -n "${SCHED_NODE}" && -n "${SCHED_STEP}" ]] || {
    echo "no scheduler.node / scheduler.step (repo param file: node=[${SCHED_NODE}] step=[${SCHED_STEP}])" >&2
    return 2
  }
  local prefix="${LAST_PREFIX}"
  timeout --signal=INT --kill-after=5 60 python3 "${PROBE}" "$1" "$2" "$3" "$4" "$5" \
    --sched "${SCHED_NODE}" --step "${SCHED_STEP}" --id-prefix "${prefix}" \
    --status-out "${STATUS_FILE}" "${@:6}"
}

statuses_of() {
  python3 -c '
import json, sys
for line in open(sys.argv[1]):
    s = json.loads(line)
    if s["request_id"] == sys.argv[2]:
        print(s["state"], s["detail"])
' "${STATUS_FILE}" "$1"
}

exchange() {
  local out rc=0
  wait_for_endpoints || return 1
  next_prefix
  out="$(probe "${IN_TOPIC}" "${OUT_TOPIC}" "$1" 0 30 "${@:2}" 2>"${BATS_TEST_TMPDIR}/probe.err")" || rc=$?
  RECEIVED="$(head -n 1 <<<"${out}")"
  if [[ "${rc}" -ne 0 || -z "${RECEIVED}" ]]; then
    echo "no ObjectPoseArray on ${OUT_TOPIC} for case $1 (probe exit ${rc}):"
    cat "${BATS_TEST_TMPDIR}/probe.err"
    dump_node_log
    return 1
  fi
  echo "received: ${RECEIVED}"
}

send_case() {
  local rc=0
  wait_for_endpoints || return 1
  next_prefix
  RECEIVED_ALL="$(probe "${IN_TOPIC}" "${OUT_TOPIC}" "$1" "$2" "${3:-3}" "${@:4}" \
    2>"${BATS_TEST_TMPDIR}/probe.err")" || rc=$?
  if [[ "${rc}" -ne 0 ]]; then
    echo "pose_probe failed (exit ${rc}):"
    cat "${BATS_TEST_TMPDIR}/probe.err"
    dump_node_log
    return 1
  fi
  RECEIVED_COUNT="$(grep -c . <<<"${RECEIVED_ALL}" || true)"
  echo "case $1 x$2: ${RECEIVED_COUNT} ObjectPoseArray received"
}

check_received() {
  python3 -c '
import json, math, sys
m = json.loads(sys.argv[1])
poses = m["poses"]
def close(a, b, tol=1e-6):
    return len(a) == len(b) and all(abs(x - y) <= tol for x, y in zip(a, b))
def rot_z(q):
    x, y, z, w = q
    return [2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y)]
exec(sys.argv[2])
' "${RECEIVED}" "$1"
}

expect_singular_marker() {
  python3 - "$@" <<'PY'
import re
import sys

text, name, instance, angle, limit = sys.argv[1:]
prefix = f"NearSingular prompt_name={name} instance_id={instance}"
matches = re.findall(re.escape(prefix) + r" angle_deg=([0-9.]+) min_singular_angle_deg=([0-9.]+)", text)
assert len(matches) == 1, text
actual, threshold = map(float, matches[0])
assert abs(actual - float(angle)) < 0.01 and threshold == float(limit), text
PY
}
