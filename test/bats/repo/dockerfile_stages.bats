#!/usr/bin/env bats

setup() {
  load test_helper
}

dockerfile_stages() {
  awk 'toupper($1) == "FROM" {
         n = 2; while ($n ~ /^--/) n++
         if (toupper($(n + 1)) == "AS") print $(n + 2), $n
       }' "${RS_SRC}/Dockerfile"
}

stage_chain() {
  local s="$1" stages parent
  stages="$(dockerfile_stages)"
  while [ -n "${s}" ]; do
    echo "${s}"
    parent="$(awk -v s="${s}" '$1 == s {print $2}' <<<"${stages}")"
    s="${parent}"
    awk -v s="${s}" '$1 == s {f = 1} END {exit !f}' <<<"${stages}" || break
  done
}

@test "Dockerfile defines a rust-base stage" {
  run dockerfile_stages
  echo "${output}"
  grep -q '^rust-base ' <<<"${output}"
}

@test "devel extends rust-base (rust-base is in devel's FROM chain)" {
  run stage_chain devel
  echo "devel chain: ${output//$'\n'/ <- }"
  grep -qx 'rust-base' <<<"${output}"
}
