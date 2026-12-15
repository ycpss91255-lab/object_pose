#!/usr/bin/env bats

IFACE_DIR="${RS_WS:-/tmp/rs_ws}/interfaces"
IFACE_REMOTE="${IFACE_DIR}/remote/fixture_iface"
IFACE_TAG="v0.0.1"
IFACE_ENTRY="fixture_iface"
IFACE_BROKEN="rs_fixture_broken"
IFACE_LIGHT_TAG="v0.0.1-light"
IFACE_POST_TAG_MARKER="POST_TAG_MARKER"

iface_make_remote() {
  if [[ -d "${IFACE_REMOTE}/.git" ]]; then
    return 0
  fi
  mkdir -p "${IFACE_REMOTE}/rs_fixture_msgs" "${IFACE_REMOTE}/${IFACE_BROKEN}"
  cp -a "${RS_FIXTURES}/rs_fixture_msgs/." "${IFACE_REMOTE}/rs_fixture_msgs/"
  cat >"${IFACE_REMOTE}/${IFACE_BROKEN}/package.xml" <<EOF
<?xml version="1.0"?>
<package format="3">
  <name>${IFACE_BROKEN}</name>
  <version>0.0.0</version>
  <description>Spec fixture: a package whose build always fails.</description>
  <maintainer email="noreply@example.com">object_pose</maintainer>
  <license>Apache-2.0</license>
  <buildtool_depend>ament_cmake</buildtool_depend>
  <depend>rs_fixture_no_such_package</depend>
  <export>
    <build_type>ament_cmake</build_type>
  </export>
</package>
EOF
  cat >"${IFACE_REMOTE}/${IFACE_BROKEN}/CMakeLists.txt" <<EOF
cmake_minimum_required(VERSION 3.8)
project(${IFACE_BROKEN})
find_package(rs_fixture_no_such_package REQUIRED)
message(FATAL_ERROR "${IFACE_BROKEN} must never be built")
EOF
  local -a g=(git -C "${IFACE_REMOTE}" -c user.name=spec -c user.email=spec@example.invalid)
  "${g[@]}" init -q -b main
  "${g[@]}" add -A
  "${g[@]}" commit -q -m fixture
  "${g[@]}" tag -a "${IFACE_TAG}" -m "${IFACE_TAG}"
  "${g[@]}" tag "${IFACE_LIGHT_TAG}"
  : >"${IFACE_REMOTE}/${IFACE_POST_TAG_MARKER}"
  "${g[@]}" add -A
  "${g[@]}" commit -q -m "after the tag"
}

IFACE_CARGO_REMOTE="${IFACE_DIR}/remote/fixture_cargo_iface"
IFACE_CARGO_ENTRY="fixture_cargo_iface"
IFACE_CARGO_MEMBER="rs_fixture_cargo_core"

iface_make_cargo_remote() {
  if [[ -d "${IFACE_CARGO_REMOTE}/.git" ]]; then
    return 0
  fi
  mkdir -p "${IFACE_CARGO_REMOTE}/rs_fixture_msgs" "${IFACE_CARGO_REMOTE}/core/src"
  cp -a "${RS_FIXTURES}/rs_fixture_msgs/." "${IFACE_CARGO_REMOTE}/rs_fixture_msgs/"
  cat >"${IFACE_CARGO_REMOTE}/Cargo.toml" <<EOF
[workspace]
resolver = "2"
members = ["core"]
EOF
  cat >"${IFACE_CARGO_REMOTE}/core/Cargo.toml" <<EOF
[package]
name = "${IFACE_CARGO_MEMBER}"
version = "0.0.0"
edition = "2021"
EOF
  : >"${IFACE_CARGO_REMOTE}/core/src/lib.rs"
  local -a g=(git -C "${IFACE_CARGO_REMOTE}" -c user.name=spec -c user.email=spec@example.invalid)
  "${g[@]}" init -q -b main
  "${g[@]}" add -A
  "${g[@]}" commit -q -m fixture
  "${g[@]}" tag -a "${IFACE_TAG}" -m "${IFACE_TAG}"
}

iface_build_cargo_once() {
  local ws="${IFACE_DIR}/cargo_ws"
  if [[ ! -f "${ws}.status" ]]; then
    mkdir -p "${IFACE_DIR}"
    iface_make_cargo_remote
    cat >"${IFACE_DIR}/cargo.repos" <<EOF
repositories:
  ${IFACE_CARGO_ENTRY}:
    type: git
    url: file://${IFACE_CARGO_REMOTE}
    version: ${IFACE_TAG}
EOF
    iface_packages "${IFACE_DIR}/cargo_msgs.packages" rs_fixture_msgs
    local rc=0
    interfaces-build "${IFACE_DIR}/cargo.repos" "${IFACE_DIR}/cargo_msgs.packages" "${ws}" \
      >"${ws}.log" 2>&1 || rc=$?
    echo "${rc}" >"${ws}.status"
  fi
}

iface_repos() {
  cat >"$1" <<EOF
repositories:
  ${IFACE_ENTRY}:
    type: git
    url: file://${IFACE_REMOTE}
    version: $2
EOF
}

iface_packages() {
  local f="$1"
  shift
  printf '# spec packages file\n' >"${f}"
  printf '%s\n' "$@" >>"${f}"
}

iface_build_tag_once() {
  local ws="${IFACE_DIR}/tag_ws"
  if [[ ! -f "${ws}.status" ]]; then
    mkdir -p "${IFACE_DIR}"
    iface_make_remote
    iface_repos "${IFACE_DIR}/tag.repos" "${IFACE_TAG}"
    iface_packages "${IFACE_DIR}/msgs.packages" rs_fixture_msgs
    local rc=0
    interfaces-build "${IFACE_DIR}/tag.repos" "${IFACE_DIR}/msgs.packages" "${ws}" \
      >"${ws}.log" 2>&1 || rc=$?
    echo "${rc}" >"${ws}.status"
  fi
}

setup() {
  load test_helper
  mkdir -p "${IFACE_DIR}"
}

@test "a tag-pinned entry builds into <workspace>/install" {
  iface_build_tag_once
  cat "${IFACE_DIR}/tag_ws.log"
  [ "$(cat "${IFACE_DIR}/tag_ws.status")" = "0" ]
  [ -f "${IFACE_DIR}/tag_ws/install/setup.bash" ]
}

@test "after sourcing the install tree, ros2 interface show finds the listed package's message" {
  iface_build_tag_once
  [ "$(cat "${IFACE_DIR}/tag_ws.status")" = "0" ] || { cat "${IFACE_DIR}/tag_ws.log"; false; }
  run timeout --signal=INT --kill-after=5 60 bash -c \
    'source "$1/install/setup.bash" && ros2 interface show rs_fixture_msgs/msg/Ping' \
    bash "${IFACE_DIR}/tag_ws"
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -q 'seq' <<<"${output}"
}

@test "a branch as version is rejected, naming the entry and the version" {
  iface_make_remote
  iface_repos "${IFACE_DIR}/branch.repos" main
  iface_packages "${IFACE_DIR}/msgs.packages" rs_fixture_msgs
  run interfaces-build "${IFACE_DIR}/branch.repos" "${IFACE_DIR}/msgs.packages" "${IFACE_DIR}/branch_ws"
  echo "${output}"
  [ "${status}" -ne 0 ]
  grep -q "${IFACE_ENTRY}" <<<"${output}"
  grep -q 'main' <<<"${output}"
  [ ! -e "${IFACE_DIR}/branch_ws/src/${IFACE_ENTRY}" ]
}

@test "a commit hash as version is rejected, naming the entry and the version" {
  iface_make_remote
  local sha
  sha="$(git -C "${IFACE_REMOTE}" rev-parse HEAD)"
  iface_repos "${IFACE_DIR}/sha.repos" "${sha}"
  iface_packages "${IFACE_DIR}/msgs.packages" rs_fixture_msgs
  run interfaces-build "${IFACE_DIR}/sha.repos" "${IFACE_DIR}/msgs.packages" "${IFACE_DIR}/sha_ws"
  echo "${output}"
  [ "${status}" -ne 0 ]
  grep -q "${IFACE_ENTRY}" <<<"${output}"
  grep -q "${sha}" <<<"${output}"
  [ ! -e "${IFACE_DIR}/sha_ws/src/${IFACE_ENTRY}" ]
}

@test "the tag-pinned build has only the listed package, not the repo's other one" {
  iface_build_tag_once
  [ "$(cat "${IFACE_DIR}/tag_ws.status")" = "0" ] || { cat "${IFACE_DIR}/tag_ws.log"; false; }
  ls "${IFACE_DIR}/tag_ws/install"
  [ -d "${IFACE_DIR}/tag_ws/install/rs_fixture_msgs" ]
  [ ! -e "${IFACE_DIR}/tag_ws/install/${IFACE_BROKEN}" ]
}

@test "a listed package missing from the imported sources fails, naming it" {
  iface_make_remote
  iface_repos "${IFACE_DIR}/tag.repos" "${IFACE_TAG}"
  iface_packages "${IFACE_DIR}/missing.packages" rs_fixture_msgs rs_fixture_not_in_repo
  run interfaces-build "${IFACE_DIR}/tag.repos" "${IFACE_DIR}/missing.packages" "${IFACE_DIR}/missing_ws"
  echo "${output}"
  [ "${status}" -ne 0 ]
  grep -q 'rs_fixture_not_in_repo' <<<"${output}"
}

@test "a non-empty repos file with an empty packages file fails, naming the packages file" {
  iface_make_remote
  iface_repos "${IFACE_DIR}/tag.repos" "${IFACE_TAG}"
  : >"${IFACE_DIR}/none.packages"
  run interfaces-build "${IFACE_DIR}/tag.repos" "${IFACE_DIR}/none.packages" "${IFACE_DIR}/none_ws"
  echo "${output}"
  [ "${status}" -ne 0 ]
  grep -q 'none.packages' <<<"${output}"
  [ ! -e "${IFACE_DIR}/none_ws/install/rs_fixture_msgs" ]
}

@test "a non-empty repos file with a comments-only packages file fails, naming the packages file" {
  iface_make_remote
  iface_repos "${IFACE_DIR}/tag.repos" "${IFACE_TAG}"
  iface_packages "${IFACE_DIR}/comments.packages"
  run interfaces-build "${IFACE_DIR}/tag.repos" "${IFACE_DIR}/comments.packages" "${IFACE_DIR}/comments_ws"
  echo "${output}"
  [ "${status}" -ne 0 ]
  grep -q 'comments.packages' <<<"${output}"
  [ ! -e "${IFACE_DIR}/comments_ws/install/rs_fixture_msgs" ]
}

@test "an empty repos file with an empty packages file builds, and its install tree can be sourced" {
  : >"${IFACE_DIR}/empty.repos"
  : >"${IFACE_DIR}/empty.packages"
  run interfaces-build "${IFACE_DIR}/empty.repos" "${IFACE_DIR}/empty.packages" "${IFACE_DIR}/empty_ws"
  echo "${output}"
  [ "${status}" -eq 0 ]
  run bash -c 'source "$1/install/setup.bash"' bash "${IFACE_DIR}/empty_ws"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "the build checks out the pinned tag, not the later commit on main" {
  iface_build_tag_once
  [ "$(cat "${IFACE_DIR}/tag_ws.status")" = "0" ] || { cat "${IFACE_DIR}/tag_ws.log"; false; }
  local src="${IFACE_DIR}/tag_ws/src/${IFACE_ENTRY}"
  [ -d "${src}" ]
  ls -a "${src}"
  [ ! -e "${src}/${IFACE_POST_TAG_MARKER}" ]
}

@test "a lightweight tag passes the tag check" {
  iface_make_remote
  iface_repos "${IFACE_DIR}/light.repos" "${IFACE_LIGHT_TAG}"
  : >"${IFACE_DIR}/light.packages"
  run interfaces-build "${IFACE_DIR}/light.repos" "${IFACE_DIR}/light.packages" "${IFACE_DIR}/light_ws"
  echo "${output}"
  [ "${status}" -ne 0 ]
  ! grep -q 'is not a tag' <<<"${output}" || false
  grep -q 'light.packages lists no packages' <<<"${output}"
}

@test "a version that is a glob matching a tag is rejected as not a tag" {
  iface_make_remote
  iface_repos "${IFACE_DIR}/glob.repos" 'v0.0.*'
  iface_packages "${IFACE_DIR}/msgs.packages" rs_fixture_msgs
  run interfaces-build "${IFACE_DIR}/glob.repos" "${IFACE_DIR}/msgs.packages" "${IFACE_DIR}/glob_ws"
  echo "${output}"
  [ "${status}" -eq 1 ]
  grep -qF "entry ${IFACE_ENTRY}: version v0.0.* is not a tag" <<<"${output}"
  [ ! -e "${IFACE_DIR}/glob_ws/src/${IFACE_ENTRY}" ]
}

@test "an entry with no url is rejected as such, naming the entry" {
  printf 'repositories:\n  %s:\n    type: git\n    version: %s\n' \
    "${IFACE_ENTRY}" "${IFACE_TAG}" >"${IFACE_DIR}/nourl.repos"
  iface_packages "${IFACE_DIR}/msgs.packages" rs_fixture_msgs
  run interfaces-build "${IFACE_DIR}/nourl.repos" "${IFACE_DIR}/msgs.packages" "${IFACE_DIR}/nourl_ws"
  echo "${output}"
  [ "${status}" -eq 1 ]
  grep -qF "entry ${IFACE_ENTRY}: no url" <<<"${output}"
}

@test "an entry with no type is rejected as such, naming the entry" {
  printf 'repositories:\n  %s:\n    url: file://%s\n    version: %s\n' \
    "${IFACE_ENTRY}" "${IFACE_REMOTE}" "${IFACE_TAG}" >"${IFACE_DIR}/notype.repos"
  iface_packages "${IFACE_DIR}/msgs.packages" rs_fixture_msgs
  run interfaces-build "${IFACE_DIR}/notype.repos" "${IFACE_DIR}/msgs.packages" "${IFACE_DIR}/notype_ws"
  echo "${output}"
  [ "${status}" -eq 1 ]
  grep -qF "entry ${IFACE_ENTRY}: type must be git, got ''" <<<"${output}"
}

@test "a repo whose root is a Cargo workspace builds the listed package from its subdirectory" {
  iface_build_cargo_once
  cat "${IFACE_DIR}/cargo_ws.log"
  [ "$(cat "${IFACE_DIR}/cargo_ws.status")" = "0" ]
  [ -d "${IFACE_DIR}/cargo_ws/install/rs_fixture_msgs" ]
}

@test "a repo whose root is a Cargo workspace installs only the listed package, not the workspace members" {
  iface_build_cargo_once
  [ "$(cat "${IFACE_DIR}/cargo_ws.status")" = "0" ] || { cat "${IFACE_DIR}/cargo_ws.log"; false; }
  run find "${IFACE_DIR}/cargo_ws/install" -mindepth 1 -maxdepth 1 -type d -printf '%f\n'
  echo "${output}"
  [ "${output}" = "rs_fixture_msgs" ]
}
