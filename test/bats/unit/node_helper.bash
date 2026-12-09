# Shared helpers for the specs that run the node object_pose
# (06_example_node, 07_param_layers_qos). Load after test_helper.
#
# The repo is colcon-built once per container run from its own writable
# copy (${RS_WS}/node_src). That copy also gets files planted under config/
# that are not top-level *.param.yaml (a base component directory
# config/shell/ and a stray top-level file): only the top-level
# *.param.yaml files may end up in share/node_ros/config/ (07 checks this).
#
# Each node test runs on its own ROS_DOMAIN_ID (localhost only), under a
# timeout; node_teardown stops the node (and the launch process).
#
# Scheduler integration (pipeline_scheduler v0.1.1, contract 1.2 / 1.3 / 5):
# the node computes a request only on a StepCommand ONCE for its step, so
# exchange / send_case drive it through <SCHED_NODE>/step_command and record
# <SCHED_NODE>/step_status. SCHED_NODE / SCHED_STEP default to the repo
# param file's scheduler.node / scheduler.step; a test that starts the node
# with other values (-p scheduler.node:=...) sets them to match.

NODE=/t/object_pose
IN_TOPIC=/t/object_pose/input/geometry
OUT_TOPIC=/t/object_pose/output/pose
NODE_WS="${RS_WS}/node_ws"
NODE_SRC="${RS_WS}/node_src"

# Files planted in the build copy, relative to its root (see above).
RS_PLANTED_CONFIG=(config/shell/x config/shell/extra.param.yaml config/notes.txt)

# Call from setup(): sources the install, sets the per-test node state.
# <domain base>: ROS_DOMAIN_ID = base + test number (one base per file).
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

# repo_sched_param <name>: scheduler.<name> of the repo param file (empty
# when it has none).
repo_sched_param() {
  python3 -c '
import sys, yaml
p = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
print(p.get("scheduler", {}).get(sys.argv[2], ""))
' "${RS_SRC}/config/object_pose.param.yaml" "$1" 2>/dev/null || true
}

# Call from teardown().
node_teardown() {
  local pid
  for pid in "${PUB_PID}" "${NODE_PID}"; do
    [[ -n "${pid}" ]] || continue
    # GNU timeout leads its own process group: signal the whole group so
    # `ros2 launch` and the node it started both go.
    kill -INT -- "-${pid}" 2>/dev/null || kill -INT "${pid}" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "${pid}" 2>/dev/null || break
      sleep 0.5
    done
    kill -KILL -- "-${pid}" 2>/dev/null || kill -KILL "${pid}" 2>/dev/null || true
  done
  wait 2>/dev/null || true
  # `ros2 topic pub` has no --no-daemon and starts a ros2 daemon: stop it.
  ros2 daemon stop >/dev/null 2>&1 || true
}

# colcon build the build copy once per container run (node_ros and what it
# depends on); records exit status and log.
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

# Fail the test (with the build log) unless colcon built node_ros.
require_build() {
  if [[ "$(cat "${NODE_WS}/build.status")" != "0" ]]; then
    echo "colcon build of node_ros failed:"
    tail -n 60 "${NODE_WS}/build.log"
    return 1
  fi
  [[ -f "${NODE_WS}/install/setup.bash" ]] || { echo "no install/setup.bash"; return 1; }
}

# share/node_ros of the colcon install.
share_dir() {
  ros2 pkg prefix --share node_ros 2>/dev/null
}

# Installed repo param file (fails if missing).
repo_params() {
  local f
  f="$(share_dir)/config/object_pose.param.yaml"
  [[ -f "${f}" ]] || { echo "not installed: ${f}" >&2; return 1; }
  echo "${f}"
}

# start_node <cmd...>: run cmd under timeout (its own process group), in
# the background.
start_node() {
  timeout --signal=INT --kill-after=5 120 "$@" >"${NODE_LOG}" 2>&1 3>&- &
  NODE_PID=$!
}

# start_launch [<name>:=<value>...]: `ros2 launch` the installed
# object_pose.launch.xml pushed into namespace /t, via a wrapper launch file
# that passes the given launch arguments to the include.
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

# start_run <ros args...>: `ros2 run node_ros object_pose` in namespace /t.
start_run() {
  require_build || return 1
  start_node ros2 run node_ros object_pose --ros-args -r __ns:=/t "$@"
}

# All topics listed under "<section>:" of `ros2 node info`.
node_topics_all() {
  local section="$1" info="$2"
  awk -v want="  ${section}:" '
    /^  [A-Z][A-Za-z ]*:$/ { insec = ($0 == want); next }
    insec && /^    \// { sub(/^ +/, ""); sub(/:.*/, ""); print }
  ' <<<"${info}" | sort
}

# The data topics under "<section>:" of `ros2 node info`: minus the ones
# every node has and the scheduler's (<SCHED_NODE>/...).
node_topics() {
  node_topics_all "$@" | grep -vxE '/parameter_events|/rosout' |
    { if [[ -n "${SCHED_NODE}" ]]; then grep -vF "${SCHED_NODE}/"; else cat; fi; } || true
}

dump_node_log() {
  echo "node log:"
  cat "${NODE_LOG}"
}

# wait_for_endpoints: poll `ros2 node info /t/object_pose` until it shows a
# subscriber and a publisher of its own (~30 s). Sets SUBS / PUBS.
wait_for_endpoints() {
  local info=""
  SUBS="" PUBS=""
  for _ in $(seq 1 15); do
    if ! kill -0 "${NODE_PID}" 2>/dev/null; then
      echo "node exited early"
      dump_node_log
      return 1
    fi
    info="$(ros2 node info --no-daemon --spin-time 1 "${NODE}" 2>/dev/null)" || true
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

# Topic driver: test/bats/unit/pose_probe.py (rclpy; cases mixed, good,
# tilted, all_bad, empty -- see its docstring).
PROBE="${BATS_TEST_DIRNAME}/pose_probe.py"

# next_prefix: the request id prefix of the next probe call (call it in
# the test's shell, not in a $(...)): req, req2, req3, ... Each call in a
# test gets its own, so a later call never pairs with an input left from an
# earlier one. Sets LAST_PREFIX.
next_prefix() {
  PROBE_RUNS=$((PROBE_RUNS + 1))
  LAST_PREFIX=req
  [[ "${PROBE_RUNS}" -eq 1 ]] || LAST_PREFIX="req${PROBE_RUNS}"
}

# probe <in> <out> <case> <count> <listen> [probe options...]: run
# pose_probe.py against SCHED_NODE / SCHED_STEP with request ids
# <LAST_PREFIX>-<n>. Its StepStatus records are appended to STATUS_FILE.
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

# statuses_of <request_id>: "<state> <detail>" per StepStatus of that
# request on STATUS_FILE, in order (states: 1 STARTED, 2 DONE, 3 FAILED).
statuses_of() {
  python3 -c '
import json, sys
for line in open(sys.argv[1]):
    s = json.loads(line)
    if s["request_id"] == sys.argv[2]:
        print(s["state"], s["detail"])
' "${STATUS_FILE}" "$1"
}

# exchange <case> [probe options...]: send a StepCommand ONCE and publish
# the case's ObjectGeometryArray (same request_id) on the input every 0.5 s
# until one ObjectPoseArray arrives on the output (~30 s); sets RECEIVED to
# that message as JSON.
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

# send_case <case> <count> [<listen s> [probe options...]]: send <count>
# requests (StepCommand ONCE + the case's ObjectGeometryArray) at
# 10 Hz, listen <listen s> (default 3) more; sets RECEIVED_ALL to every
# ObjectPoseArray received (one JSON per line, empty if none) and
# RECEIVED_COUNT to their number.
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

# check_received <python>: run the Python statements with `m` = RECEIVED
# (dict), `poses` = m["poses"], `close(a, b)` (element-wise, 1e-6) and
# `rot_z(q)` (+Z rotated by quaternion q = [x, y, z, w]); fails on an
# AssertionError and prints it.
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
