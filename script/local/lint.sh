#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=script/local/_compose.sh
source "$(dirname "${BASH_SOURCE[0]}")/_compose.sh"
cd "${repo_root}"

fmt='cargo fmt --all --check'
clippy='cargo clippy --workspace --all-targets --locked -- -D warnings'
case "${1:-}" in
  '') snippet="${fmt} && ${clippy}" ;;
  fmt) snippet="${fmt}" ;;
  clippy) snippet="${clippy}" ;;
  *)
    echo "usage: lint.sh [fmt|clippy]" >&2
    exit 2
    ;;
esac

./script/build.sh devel
rs_compose_run devel ro -- "${snippet}"
