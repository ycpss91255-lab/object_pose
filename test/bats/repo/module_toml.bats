#!/usr/bin/env bats
# object_pose#1: module.toml at the repo root, in the format of the
# pipeline_scheduler contract crate: [module] name, [[inputs]] /
# [[outputs]] with port and type, no request_params. Its ports must be the
# ports of the repo param file's topics (topics.input.<port>,
# topics.output.<port>). Test-tools image, repo mounted read-only.

setup() {
  load test_helper
  MOD="${RS_SRC}/module.toml"
  CONFIG="${RS_SRC}/config/object_pose.param.yaml"
}

require_module() {
  [ -f "${MOD}" ] || { echo "missing module.toml"; return 1; }
}

# Sorted ports of module.toml's [[inputs]] or [[outputs]].
module_ports() {
  yq -p toml -oy ".$1 // [] | .[].port" "${MOD}" | sort
}

# Sorted ports under topics.<input|output> of the repo param file.
param_ports() {
  yq -oy ".\"/**\".ros__parameters.topics.$1 // {} | keys | .[]" "${CONFIG}" | sort
}

@test "module.toml exists and parses as TOML" {
  require_module
  yq -p toml -oy '.' "${MOD}" >/dev/null
}

@test "[module] name is object_pose" {
  require_module
  run yq -p toml -oy '.module.name' "${MOD}"
  echo "name=[${output}]"
  [ "${output}" = object_pose ]
}

@test "one input: port geometry, type vision_interfaces/msg/ObjectGeometryArray" {
  require_module
  run yq -p toml -oy '.inputs | length' "${MOD}"
  [ "${output}" = 1 ]
  [ "$(yq -p toml -oy '.inputs[0].port' "${MOD}")" = geometry ]
  [ "$(yq -p toml -oy '.inputs[0].type' "${MOD}")" = vision_interfaces/msg/ObjectGeometryArray ]
}

@test "one output: port pose, type vision_interfaces/msg/ObjectPoseArray" {
  require_module
  run yq -p toml -oy '.outputs | length' "${MOD}"
  [ "${output}" = 1 ]
  [ "$(yq -p toml -oy '.outputs[0].port' "${MOD}")" = pose ]
  [ "$(yq -p toml -oy '.outputs[0].type' "${MOD}")" = vision_interfaces/msg/ObjectPoseArray ]
}

@test "no request_params anywhere in module.toml" {
  require_module
  run yq -p toml -oy '[.. | select(tag == "!!map") | keys | .[] | select(. == "request_params")] | length' "${MOD}"
  echo "request_params keys: ${output}"
  [ "${output}" = 0 ]
}

@test "only the keys module, inputs, outputs at the top level" {
  require_module
  run yq -p toml -oy 'keys | sort | join(" ")' "${MOD}"
  echo "top-level keys: ${output}"
  [ "${output}" = "inputs module outputs" ]
}

@test "input ports of module.toml == topics.input.* of the repo param file" {
  require_module
  [ -f "${CONFIG}" ] || { echo "missing config/object_pose.param.yaml"; false; }
  local m p
  m="$(module_ports inputs)"
  p="$(param_ports input)"
  echo "module.toml inputs: [${m//$'\n'/ }] param file topics.input: [${p//$'\n'/ }]"
  [ -n "${m}" ]
  [ "${m}" = "${p}" ]
}

@test "output ports of module.toml == topics.output.* of the repo param file" {
  require_module
  [ -f "${CONFIG}" ] || { echo "missing config/object_pose.param.yaml"; false; }
  local m p
  m="$(module_ports outputs)"
  p="$(param_ports output)"
  echo "module.toml outputs: [${m//$'\n'/ }] param file topics.output: [${p//$'\n'/ }]"
  [ -n "${m}" ]
  [ "${m}" = "${p}" ]
}
