#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_compose.sh"
cd "${repo_root}"

mkdir -p target
trap 'echo "SCOPE FAIL"' ERR
./script/build.sh devel >target/scope-build.log 2>&1
params=config/object_pose.param.yaml
angle="$(awk '$1=="min_singular_angle_deg:" {print $2}' "${params}")"
points="$(awk '$1=="min_points:" {print $2}' "${params}")"
rs_compose_run devel ro -e CARGO_NET_OFFLINE=true \
  -- 'cargo run --quiet --locked --release -p node_core --example scope -- "$@"' "${angle}" "${points}" 2>>target/scope-build.log
echo "SCOPE PASS"
