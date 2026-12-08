#!/usr/bin/env bats
# object_pose#1: the parameters of object_pose (doc/node-spec.md, "參數").
# Every default lives in config/object_pose.param.yaml only (no default in
# code, D50), validated by schema/object_pose.schema.json:
#   orientation.method        enum normal_reference_x | shortest_arc,
#                             default normal_reference_x
#   orientation.normal_facing enum toward_camera | away_from_camera |
#                             as_given, default toward_camera
#   min_points                integer >= 1, default 3
#   topics.input.geometry     ~/input/geometry
#   topics.output.pose        ~/output/pose
#   qos.input.geometry / qos.output.pose: between processing stages,
#                             reliable, volatile, keep_last, depth >= 1
# The template's example parameter processing.prefix is gone.
# In this suite (not test/bats/repo): param_schema.sh needs PyYAML and
# jsonschema, which the devel-test image has.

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

# param_get <dotted.name>: the repo param file's value under /** ros__parameters.
param_get() {
  python3 -c '
import sys, yaml
v = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
for k in sys.argv[2].split("."):
    v = v[k]
print(v)
' "${CONFIG}" "$1"
}

# edited <dotted.name> [<yaml value>]: path of a copy of the repo param
# file with that parameter set to the value, or removed when none is given.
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

# validate <param file>: run param_schema.sh against the repo schema.
validate() {
  run "${PS}" "$1" "${SCHEMA}"
  echo "exit=${status}"
  echo "${output}"
}

# --- files -------------------------------------------------------------------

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

# --- defaults (repo param file) ------------------------------------------------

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

@test "the param file has exactly topics, qos, orientation, min_points (no processing)" {
  require_files
  run python3 -c '
import sys, yaml
p = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
print(sorted(p))
assert sorted(p) == ["min_points", "orientation", "qos", "topics"], sorted(p)
assert sorted(p["orientation"]) == ["method", "normal_facing"], sorted(p["orientation"])
' "${CONFIG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

# --- schema: required ------------------------------------------------------------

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

# --- schema: enums -------------------------------------------------------------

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

# --- schema: min_points ----------------------------------------------------------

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
