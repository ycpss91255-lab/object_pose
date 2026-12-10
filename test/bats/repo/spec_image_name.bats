#!/usr/bin/env bats

setup() {
  load test_helper
  IMAGE_HELPER="${RS_SRC}/test/bats/image/test_helper.bash"
}

spec_repo_default() {
  env -u RS_SPEC_REPO RS_SRC="${RS_SRC}" bash -c \
    'source "$1" && printf "%s" "${RS_SPEC_REPO}"' _ "${IMAGE_HELPER}"
}

@test "image test_helper: RS_SPEC_REPO default is not ros_node-rs-spec" {
  run spec_repo_default
  echo "RS_SPEC_REPO default=[${output}]"
  [ "${status}" -eq 0 ]
  [ "${output}" != "ros_node-rs-spec" ]
}

@test "image test_helper: RS_SPEC_REPO default starts with the repo name object_pose" {
  run spec_repo_default
  echo "RS_SPEC_REPO default=[${output}]"
  [ "${status}" -eq 0 ]
  [[ "${output}" == object_pose* ]]
}

@test "image test_helper: RS_SPEC_REPO default is object_pose-spec" {
  run spec_repo_default
  echo "RS_SPEC_REPO default=[${output}]"
  [ "${status}" -eq 0 ]
  [ "${output}" = "object_pose-spec" ]
}

@test "image test_helper: RS_SPEC_REPO is still overridable by env" {
  run env RS_SPEC_REPO=override-spec RS_SRC="${RS_SRC}" bash -c \
    'source "$1" && printf "%s" "${RS_SPEC_REPO}"' _ "${IMAGE_HELPER}"
  echo "RS_SPEC_REPO=[${output}]"
  [ "${status}" -eq 0 ]
  [ "${output}" = "override-spec" ]
}

@test "image suite: every image tag built by the tests is object_pose-spec:*" {
  local f line tag n=0
  for f in "${RS_SRC}"/test/bats/image/*.bats; do
    while IFS= read -r line; do
      n=$((n + 1))
      tag="$(env -u RS_SPEC_REPO RS_SRC="${RS_SRC}" bash -c \
        'source "$1" && eval "$2" && printf "%s" "${!3}"' _ \
        "${IMAGE_HELPER}" "${line}" "${line%%=*}")"
      echo "${f##*/}: ${line%%=*}=${tag}"
      [[ "${tag}" == object_pose-spec:* ]]
    done < <(grep -E '^[A-Z_]+_TAG=' "${f}")
  done
  [ "${n}" -gt 0 ]
}

@test "no file outside .base hardcodes ros_node-rs-spec" {
  local hits
  hits="$(cd "${RS_SRC}" && grep -rnF ros_node-rs-spec \
    --exclude-dir=.base --exclude-dir=.git --exclude-dir=target \
    --exclude="${BATS_TEST_FILENAME##*/}" . || true)"
  echo "${hits:-<none>}"
  [ -z "${hits}" ]
}
