#!/usr/bin/env bats

load test_helper

rs_apply_copy() {
  local dir="${BATS_FILE_TMPDIR}/$1"
  mkdir -p "${dir}"
  tar -C "${RS_SRC}" \
    --exclude=./.git --exclude=./target --exclude=./log \
    --exclude=./setup.local.toml --exclude=./compose.yaml \
    --exclude=./.env --exclude=./.env.generated --exclude=./.env.local \
    -cf - . | tar -C "${dir}" -xf -
  local rc=0
  (cd "${dir}" && ./script/setup.sh apply) >"${BATS_FILE_TMPDIR}/$1.log" 2>&1 || rc=$?
  echo "${rc}" >"${BATS_FILE_TMPDIR}/$1.status"
}

setup_file() {
  rs_apply_copy object_pose
  rs_apply_copy object_pose-x
  rs_apply_copy demo_ws/object_pose-x
}

rs_generated_image_name() {
  local status_file="${BATS_FILE_TMPDIR}/$1.status"
  [ "$(cat "${status_file}")" = "0" ] || {
    tail -40 "${BATS_FILE_TMPDIR}/$1.log"
    return 1
  }
  sed -n 's/^IMAGE_NAME=//p' "${BATS_FILE_TMPDIR}/$1/.env.generated" | tail -n 1
}

@test "setup.sh apply in a copy named object_pose gives IMAGE_NAME object_pose" {
  run rs_generated_image_name object_pose
  echo "IMAGE_NAME=${output} want object_pose"
  [ "${status}" -eq 0 ]
  [ "${output}" = "object_pose" ]
}

@test "setup.sh apply in a copy named object_pose-x gives IMAGE_NAME object_pose-x" {
  run rs_generated_image_name object_pose-x
  echo "IMAGE_NAME=${output} want object_pose-x"
  [ "${status}" -eq 0 ]
  [ "${output}" = "object_pose-x" ]
}

@test "two copies with different directory names get different IMAGE_NAMEs" {
  local main wt
  main="$(rs_generated_image_name object_pose)"
  wt="$(rs_generated_image_name object_pose-x)"
  echo "object_pose -> ${main}, object_pose-x -> ${wt}"
  [ -n "${main}" ]
  [ -n "${wt}" ]
  [ "${main}" != "${wt}" ]
}

@test "setup.sh apply in a copy at demo_ws/object_pose-x gives IMAGE_NAME object_pose-x" {
  run rs_generated_image_name demo_ws/object_pose-x
  echo "IMAGE_NAME=${output} want object_pose-x"
  [ "${status}" -eq 0 ]
  [ "${output}" = "object_pose-x" ]
}
