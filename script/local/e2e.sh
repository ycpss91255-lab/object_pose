#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_compose.sh"
cd "${repo_root}"

export TMPDIR="${repo_root}/target"
mkdir -p "${TMPDIR}"
log="$(mktemp)"
exec 3>&2
passed=false
finish() {
  if ! "${passed}"; then
    cat "${log}" >&3
    echo "E2E FAIL"
  fi
  rm -f "${log}"
}
trap finish EXIT

./script/build.sh test >"${log}" 2>&1
rs_compose_run test ro -e CARGO_NET_OFFLINE=true -e ROS_DOMAIN_ID=230 -e ROS_LOCALHOST_ONLY=1 \
  -- 'exec timeout --kill-after=5 600 bash script/local/e2e_run.sh' \
  <"${E2E_EXPECTED:-example/expected.yaml}" 2>"${log}"
passed=true
echo "E2E PASS"
