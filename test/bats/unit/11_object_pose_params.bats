#!/usr/bin/env bats

setup() {
  load test_helper
  CONFIG="${RS_SRC}/config/object_pose.param.yaml"
  SCHEMA="${RS_SRC}/schema/object_pose.schema.json"
  PS="${RS_SRC}/script/lint/param_schema.sh"
}

require_files() {
  [ -f "${CONFIG}" ] || { echo "missing config/object_pose.param.yaml"; return 1; }
  [ -f "${SCHEMA}" ] || { echo "missing schema/object_pose.schema.json"; return 1; }
}

param_get() {
  python3 -c '
import sys, yaml
v = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
for k in sys.argv[2].split("."):
    v = v[k]
print(v)
' "${CONFIG}" "$1"
}

edited() {
  local out="${BATS_TEST_TMPDIR}/edited.param.yaml"
  python3 -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
node = d["/**"]["ros__parameters"]
keys = sys.argv[3].split(".")
for k in keys[:-1]:
    node = node.setdefault(k, {})
if len(sys.argv) > 4:
    node[keys[-1]] = yaml.safe_load(sys.argv[4])
else:
    del node[keys[-1]]
yaml.safe_dump(d, open(sys.argv[2], "w"))
' "${CONFIG}" "${out}" "$@"
  echo "${out}"
}

validate() {
  run "${PS}" "$1" "${SCHEMA}"
  echo "exit=${status}"
  echo "${output}"
}

@test "config/object_pose.param.yaml and schema/object_pose.schema.json exist" {
  require_files
}

@test "the template's ros_node param file and schema are gone" {
  [ ! -e "${RS_SRC}/config/ros_node.param.yaml" ] || { echo "config/ros_node.param.yaml still there"; false; }
  [ ! -e "${RS_SRC}/schema/ros_node.schema.json" ] || { echo "schema/ros_node.schema.json still there"; false; }
  [ ! -e "${RS_SRC}/launch/ros_node.launch.xml" ] || { echo "launch/ros_node.launch.xml still there"; false; }
}

@test "the repo param file passes its schema" {
  require_files
  validate "${CONFIG}"
  [ "${status}" -eq 0 ]
}

@test "the schema's definition is named object_pose" {
  require_files
  python3 -c '
import json, sys
s = json.load(open(sys.argv[1]))
ref = s["properties"]["/**"]["properties"]["ros__parameters"]["$ref"]
if ref != "#/definitions/object_pose":
    sys.exit("ros__parameters $ref is %r, want #/definitions/object_pose" % ref)
' "${SCHEMA}"
}

@test "default orientation.method is normal_reference_x" {
  require_files
  run param_get orientation.method
  echo "orientation.method=[${output}]"
  [ "${output}" = normal_reference_x ]
}

@test "default orientation.normal_facing is toward_camera" {
  require_files
  run param_get orientation.normal_facing
  echo "orientation.normal_facing=[${output}]"
  [ "${output}" = toward_camera ]
}

@test "default min_points is 3" {
  require_files
  run param_get min_points
  echo "min_points=[${output}]"
  [ "${output}" = 3 ]
}

@test "topics: input geometry is ~/input/geometry, output pose is ~/output/pose, no other port" {
  require_files
  run python3 -c '
import sys, yaml
t = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]["topics"]
print(t)
assert t == {"input": {"geometry": "~/input/geometry"}, "output": {"pose": "~/output/pose"}}, t
' "${CONFIG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "qos: input.geometry and output.pose are reliable, volatile, keep_last, depth >= 1; no other port" {
  require_files
  run python3 -c '
import sys, yaml
q = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]["qos"]
print(q)
assert sorted(q) == ["input", "output"], q
assert list(q["input"]) == ["geometry"], q
assert list(q["output"]) == ["pose"], q
for e in (q["input"]["geometry"], q["output"]["pose"]):
    assert e["reliability"] == "reliable", e
    assert e["durability"] == "volatile", e
    assert e["history"] == "keep_last", e
    assert isinstance(e["depth"], int) and e["depth"] >= 1, e
' "${CONFIG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "the param file has exactly topics, qos, orientation, min_points, scheduler (no processing)" {
  require_files
  run python3 -c '
import sys, yaml
p = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
print(sorted(p))
assert sorted(p) == ["min_points", "orientation", "qos", "scheduler", "topics"], sorted(p)
assert sorted(p["orientation"]) == ["method", "min_singular_angle_deg", "normal_facing"], sorted(p["orientation"])
' "${CONFIG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "schema requires orientation.method, orientation.normal_facing and min_points" {
  require_files
  local n
  for n in orientation.method orientation.normal_facing min_points topics.input.geometry topics.output.pose; do
    validate "$(edited "${n}")"
    [ "${status}" -eq 1 ] || { echo "accepted without ${n}"; return 1; }
    grep -qF "${n##*.}" <<<"${output}" || { echo "violation does not name ${n}"; return 1; }
  done
}

@test "schema rejects the old processing.prefix and other unknown keys" {
  require_files
  validate "$(edited processing.prefix '"x"')"
  [ "${status}" -eq 1 ]
  validate "$(edited orientation.bogus 1)"
  [ "${status}" -eq 1 ]
}

@test "schema accepts every orientation.method value" {
  require_files
  local v
  for v in normal_reference_x shortest_arc; do
    validate "$(edited orientation.method "${v}")"
    [ "${status}" -eq 0 ] || { echo "rejected orientation.method: ${v}"; return 1; }
  done
}

@test "schema rejects an orientation.method outside the enum" {
  require_files
  validate "$(edited orientation.method bogus)"
  [ "${status}" -eq 1 ]
  grep -qF method <<<"${output}"
}

@test "schema accepts every orientation.normal_facing value" {
  require_files
  local v
  for v in toward_camera away_from_camera as_given; do
    validate "$(edited orientation.normal_facing "${v}")"
    [ "${status}" -eq 0 ] || { echo "rejected orientation.normal_facing: ${v}"; return 1; }
  done
}

@test "schema rejects an orientation.normal_facing outside the enum" {
  require_files
  validate "$(edited orientation.normal_facing bogus)"
  [ "${status}" -eq 1 ]
  grep -qF normal_facing <<<"${output}"
}

@test "schema accepts min_points 1 and 100" {
  require_files
  local v
  for v in 1 100; do
    validate "$(edited min_points "${v}")"
    [ "${status}" -eq 0 ] || { echo "rejected min_points: ${v}"; return 1; }
  done
}

@test "schema rejects min_points 0, -1, 2.5 and a string" {
  require_files
  local v
  for v in 0 -1 2.5 '"3"'; do
    validate "$(edited min_points "${v}")"
    [ "${status}" -eq 1 ] || { echo "accepted min_points: ${v}"; return 1; }
    grep -qF min_points <<<"${output}" || { echo "violation does not name min_points"; return 1; }
  done
}

@test "the param file sets exactly scheduler.step, .node, .wiring.enabled, .input_buffer" {
  require_files
  run python3 -c '
import sys, yaml
s = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]["scheduler"]
print(s)
assert sorted(s) == ["input_buffer", "node", "step", "wiring"], sorted(s)
assert sorted(s["wiring"]) == ["enabled"], s["wiring"]
' "${CONFIG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "default scheduler.step is a non-empty string" {
  require_files
  run python3 -c '
import sys, yaml
v = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]["scheduler"]["step"]
assert isinstance(v, str) and v, repr(v)
' "${CONFIG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "default scheduler.node is an absolute node name (starts with /, not ending with /)" {
  require_files
  run param_get scheduler.node
  echo "scheduler.node=[${output}]"
  [[ "${output}" =~ ^/.*[^/]$ ]]
}

@test "default scheduler.wiring.enabled is a bool" {
  require_files
  run python3 -c '
import sys, yaml
v = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]["scheduler"]["wiring"]["enabled"]
assert isinstance(v, bool), repr(v)
' "${CONFIG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "default scheduler.input_buffer is an integer > 0" {
  require_files
  run python3 -c '
import sys, yaml
v = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]["scheduler"]["input_buffer"]
assert isinstance(v, int) and not isinstance(v, bool) and v > 0, repr(v)
' "${CONFIG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "schema requires every scheduler.* parameter" {
  require_files
  local n
  for n in scheduler.step scheduler.node scheduler.wiring.enabled scheduler.input_buffer; do
    validate "$(edited "${n}")"
    [ "${status}" -eq 1 ] || { echo "accepted without ${n}"; return 1; }
    grep -qF "${n##*.}" <<<"${output}" || { echo "violation does not name ${n}"; return 1; }
  done
}

@test "schema accepts other valid scheduler values" {
  require_files
  local f
  for f in 'scheduler.step "seg_a"' 'scheduler.node "/vision/pipeline_scheduler"' \
    'scheduler.node "/pipeline_scheduler"' 'scheduler.wiring.enabled false' \
    'scheduler.wiring.enabled true' 'scheduler.input_buffer 1' 'scheduler.input_buffer 64'; do
    # shellcheck disable=SC2086
    validate "$(edited ${f})"
    [ "${status}" -eq 0 ] || { echo "rejected ${f}"; return 1; }
  done
}

@test "schema rejects an empty scheduler.step" {
  require_files
  validate "$(edited scheduler.step '""')"
  [ "${status}" -eq 1 ]
  grep -qF step <<<"${output}"
}

@test "schema rejects a scheduler.node that is not an absolute node name" {
  require_files
  local v
  for v in '""' pipeline_scheduler '"/"' '"/vision/pipeline_scheduler/"' 3; do
    validate "$(edited scheduler.node "${v}")"
    [ "${status}" -eq 1 ] || { echo "accepted scheduler.node: ${v}"; return 1; }
    grep -qF node <<<"${output}" || { echo "violation does not name node"; return 1; }
  done
}

@test "schema rejects a non-bool scheduler.wiring.enabled" {
  require_files
  local v
  for v in '"true"' 1; do
    validate "$(edited scheduler.wiring.enabled "${v}")"
    [ "${status}" -eq 1 ] || { echo "accepted scheduler.wiring.enabled: ${v}"; return 1; }
    grep -qF enabled <<<"${output}" || { echo "violation does not name enabled"; return 1; }
  done
}

@test "schema rejects scheduler.input_buffer 0, -1, 2.5 and a string" {
  require_files
  local v
  for v in 0 -1 2.5 '"8"'; do
    validate "$(edited scheduler.input_buffer "${v}")"
    [ "${status}" -eq 1 ] || { echo "accepted scheduler.input_buffer: ${v}"; return 1; }
    grep -qF input_buffer <<<"${output}" || { echo "violation does not name input_buffer"; return 1; }
  done
}

@test "schema rejects unknown keys under scheduler and scheduler.wiring" {
  require_files
  validate "$(edited scheduler.bogus 1)"
  [ "${status}" -eq 1 ]
  validate "$(edited scheduler.wiring.bogus 1)"
  [ "${status}" -eq 1 ]
}

@test "default orientation.min_singular_angle_deg enables protection and matches README" {
  python3 - "${CONFIG}" "${RS_SRC}/README.md" <<'PY'
import sys
import yaml

key = "min_singular_angle_deg"
angle = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]["orientation"][key]
assert isinstance(angle, float) and 0 < angle < 90, angle
rows = [line.split("|") for line in open(sys.argv[2]) if line.startswith("| `orientation." + key + "` |")]
assert len(rows) == 1, rows
assert float(rows[0][-2].strip(" `")) == angle, rows
PY
}

@test "schema requires orientation.min_singular_angle_deg" {
  param_get orientation.min_singular_angle_deg
  validate "$(edited orientation.min_singular_angle_deg)"
  [ "${status}" -eq 1 ]
  grep -qF min_singular_angle_deg <<<"${output}"
}

@test "schema accepts min_singular_angle_deg at both endpoints and a fractional angle" {
  local v
  for v in 0.0 2.5 90.0; do
    validate "$(edited orientation.min_singular_angle_deg "${v}")"
    [ "${status}" -eq 0 ]
  done
}

@test "schema rejects out-of-range, nonfinite and unknown min_singular_angle_deg values" {
  local v
  for v in -0.01 90.01 .nan .inf -.inf bogus '"2.5"' true; do
    validate "$(edited orientation.min_singular_angle_deg "${v}")"
    [ "${status}" -eq 1 ]
    grep -qF min_singular_angle_deg <<<"${output}"
  done
}
