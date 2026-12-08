#!/usr/bin/env bats
# ros_node-rs#1 follow-up (shared image): a `rust-base` stage that
# downstream repos (e.g. interface packages) can `FROM`. It carries ROS 2
# + the Rust toolchain + Rust interface bindings + the colcon cargo
# plugins, and nothing per-user: no image user, no entrypoint, ends as
# root -- each consumer adds its own user layer and entrypoint.

load test_helper

RUST_BASE_TAG="${RS_SPEC_REPO}:rust-base"

setup_file() {
  rs_build_once rust-base "${RUST_BASE_TAG}"
}

@test "rust-base stage builds on its own (--target rust-base)" {
  run rs_build_status "${RUST_BASE_TAG}"
  [ "${output}" = "0" ] || { rs_build_log "${RUST_BASE_TAG}" | tail -40; false; }
}

@test "rust-base runs as root (Config.User empty or root; whoami=root)" {
  run docker image inspect -f '{{.Config.User}}' "${RUST_BASE_TAG}"
  echo "Config.User=${output}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == "" || "${output}" == root || "${output}" == 0 || "${output}" == 0:0 ]]
  run docker run --rm --entrypoint whoami "${RUST_BASE_TAG}"
  echo "whoami=${output}"
  [ "${output}" = "root" ]
}

@test "rust-base has no entrypoint (Config.Entrypoint empty)" {
  # ros:<distro> images set ENTRYPOINT ["/ros_entrypoint.sh"]; rust-base
  # must clear it as well as not adding base's orchestrator.
  run docker image inspect -f '{{json .Config.Entrypoint}}' "${RUST_BASE_TAG}"
  echo "Config.Entrypoint=${output}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == null || "${output}" == "[]" ]]
}

@test "rust-base has no image user layer (no account with uid 1000-60000, no /home/user)" {
  run rs_in "${RUST_BASE_TAG}" -- \
    'getent passwd | awk -F: "\$3 >= 1000 && \$3 < 60000 {print}"; ls -d /home/* 2>/dev/null; true'
  echo "regular accounts / homes: ${output:-<none>}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "rust-base: /etc/passwd has no account with uid >= 1000 (no host account baked in)" {
  # nobody (65534) ships with the distro and is the one allowed exception.
  run rs_in "${RUST_BASE_TAG}" -- \
    'awk -F: "\$3 >= 1000 && \$1 != \"nobody\" {print}" /etc/passwd'
  echo "accounts with uid >= 1000: ${output:-<none>}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "rust-base is ROS 2 Humble" {
  run docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "${RUST_BASE_TAG}"
  [ "${status}" -eq 0 ]
  grep -qx 'ROS_DISTRO=humble' <<<"${output}"
}

@test "rust-base has cargo and rustc 1.85" {
  run rs_in "${RUST_BASE_TAG}" -- 'cargo --version && rustc --version'
  echo "${output}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"cargo 1.85"* ]]
  [[ "${output}" == *"rustc 1.85"* ]]
}

@test "rust-base has rosidl_generator_rs" {
  run rs_in "${RUST_BASE_TAG}" -- 'ros2 pkg prefix rosidl_generator_rs'
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "rust-base: colcon recognises ament_cargo packages (colcon-ros-cargo)" {
  # shellcheck disable=SC2016 # expanded in the container
  run rs_in "${RUST_BASE_TAG}" -- '
    d="$(mktemp -d)" && mkdir -p "${d}/p/src" &&
    printf "%s\n" "<?xml version=\"1.0\"?>" "<package format=\"3\"><name>p</name><version>0.0.0</version>" \
      "<description>d</description><maintainer email=\"m@example.com\">m</maintainer><license>x</license>" \
      "<export><build_type>ament_cargo</build_type></export></package>" >"${d}/p/package.xml" &&
    printf "[package]\nname = \"p\"\nversion = \"0.0.0\"\nedition = \"2021\"\n" >"${d}/p/Cargo.toml" &&
    touch "${d}/p/src/main.rs" &&
    cd "${d}" && colcon list --base-paths "${d}"'
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -E '^p[[:space:]].*\(ament_cargo\)' <<<"${output}"
}

@test "rust-base has cargo-ament-build (what colcon-ros-cargo invokes)" {
  run rs_in "${RUST_BASE_TAG}" -- 'cargo ament-build --help'
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "rust-base: any uid can write the Cargo registry under CARGO_HOME" {
  # shellcheck disable=SC2016 # expanded in the container
  run rs_in "${RUST_BASE_TAG}" --user 4242:4242 -e HOME=/tmp -- '
    echo "CARGO_HOME=${CARGO_HOME:-<unset>}"; [ -n "${CARGO_HOME:-}" ] &&
    mkdir -p "${CARGO_HOME}/registry/spec-4242" &&
    touch "${CARGO_HOME}/registry/spec-4242/probe"'
  echo "${output}"
  [ "${status}" -eq 0 ]
}
