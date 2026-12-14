#!/usr/bin/env bats

setup() {
  load test_helper
  REPOS="${RS_SRC}/interfaces.repos"
}

require_repos() {
  [ -f "${REPOS}" ] || { echo "missing interfaces.repos"; return 1; }
}

@test "interfaces.repos exists and parses as YAML with a repositories map" {
  require_repos
  yq -e '.repositories | tag == "!!map"' "${REPOS}"
}

@test "interfaces.repos: vision_interfaces is a git repository of ycpss91255-lab/vision_interfaces" {
  require_repos
  local type url
  type="$(yq '.repositories.vision_interfaces.type // ""' "${REPOS}")"
  url="$(yq '.repositories.vision_interfaces.url // ""' "${REPOS}")"
  echo "type=[${type}] url=[${url}]"
  [ "${type}" = git ]
  [[ "${url}" =~ ^https://github\.com/ycpss91255-lab/vision_interfaces(\.git)?$ ]]
}

@test "interfaces.repos: vision_interfaces version is the tag v0.1.0" {
  require_repos
  run yq '.repositories.vision_interfaces.version // ""' "${REPOS}"
  echo "version=[${output}]"
  [ "${output}" = v0.1.0 ]
}

@test "ros/package.xml has <depend>vision_interfaces</depend>" {
  run yq -p xml -oy '[.package.depend] | flatten | .[]' "${RS_SRC}/ros/package.xml"
  echo "depends: ${output//$'\n'/ }"
  grep -qx vision_interfaces <<<"${output}"
}

@test "interfaces.repos: pipeline_scheduler_msgs is a git repository of ycpss91255-lab/pipeline_scheduler" {
  require_repos
  local type url
  type="$(yq '.repositories.pipeline_scheduler_msgs.type // ""' "${REPOS}")"
  url="$(yq '.repositories.pipeline_scheduler_msgs.url // ""' "${REPOS}")"
  echo "type=[${type}] url=[${url}]"
  [ "${type}" = git ]
  [[ "${url}" =~ ^https://github\.com/ycpss91255-lab/pipeline_scheduler(\.git)?$ ]]
}

@test "interfaces.repos: pipeline_scheduler_msgs version is the tag v0.2.0-rc2" {
  require_repos
  run yq '.repositories.pipeline_scheduler_msgs.version // ""' "${REPOS}"
  echo "version=[${output}]"
  [ "${output}" = v0.2.0-rc2 ]
}

@test "interfaces.repos: vision_interfaces is still pinned (both entries present)" {
  require_repos
  run yq '.repositories | keys | sort | join(" ")' "${REPOS}"
  echo "repositories: ${output}"
  [ "${output}" = "pipeline_scheduler_msgs vision_interfaces" ]
}

@test "ros/package.xml has <depend>pipeline_scheduler_msgs</depend>" {
  run yq -p xml -oy '[.package.depend] | flatten | .[]' "${RS_SRC}/ros/package.xml"
  echo "depends: ${output//$'\n'/ }"
  grep -qx pipeline_scheduler_msgs <<<"${output}"
}

@test "interfaces.packages exists at the repo root" {
  [ -f "${RS_SRC}/interfaces.packages" ]
}

@test "interfaces.packages lists exactly vision_interfaces and pipeline_scheduler_msgs" {
  [ -f "${RS_SRC}/interfaces.packages" ] || { echo "missing interfaces.packages"; return 1; }
  run bash -c 'grep -vE "^[[:space:]]*(#.*)?$" "$1" | tr -d "[:blank:]" | sort | paste -sd " " -' bash "${RS_SRC}/interfaces.packages"
  echo "packages: [${output}]"
  [ "${output}" = "pipeline_scheduler_msgs vision_interfaces" ]
}

@test "script/entrypoint.sh sources /opt/interfaces/install/setup.bash" {
  grep -qF /opt/interfaces/install/setup.bash "${RS_SRC}/script/entrypoint.sh"
}

@test "script/local/_compose.sh sources /opt/interfaces/install/setup.bash" {
  grep -qF /opt/interfaces/install/setup.bash "${RS_SRC}/script/local/_compose.sh"
}

@test "the unit test helper sources /opt/interfaces/install/setup.bash" {
  grep -qF /opt/interfaces/install/setup.bash "${RS_SRC}/test/bats/unit/test_helper.bash"
}

@test "no file outside .base, target and the specs refers to the old /opt/interfaces_ws path" {
  run grep -rlF /opt/interfaces_ws "${RS_SRC}" \
    --exclude-dir=.git --exclude-dir=.base --exclude-dir=target --exclude-dir=log \
    --exclude=interfaces.bats --exclude=12_interfaces.bats --exclude=dockerfile_stages.bats
  echo "files: ${output:-<none>}"
  [ -z "${output}" ]
}

@test "compose.yaml has no interfaces service or interfaces build target" {
  run yq '[.services | to_entries[] | select(.key == "interfaces" or .value.build.target == "interfaces") | .key] | join(" ")' "${RS_SRC}/compose.yaml"
  echo "services: [${output}]"
  [ -z "${output}" ]
}
