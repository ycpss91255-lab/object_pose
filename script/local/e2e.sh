#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_compose.sh"
cd "${repo_root}"

log="$(mktemp)"
finish() {
  if (( $? == 0 )); then
    echo "E2E PASS"
  else
    cat "${log}" >&2
    echo "E2E FAIL"
  fi
  rm -f "${log}"
}
trap finish EXIT

./script/build.sh test >"${log}" 2>&1
rs_compose_run test ro -e CARGO_NET_OFFLINE=true -e ROS_DOMAIN_ID=230 -e ROS_LOCALHOST_ONLY=1 \
  -- 'exec timeout --kill-after=5 600 bash script/local/e2e_run.sh' \
  <"${E2E_EXPECTED:-example/expected.yaml}" 2>"${log}"
