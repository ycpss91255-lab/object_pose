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

dockerfile_lines_by_stage() {
  awk '
    /^[[:space:]]*#/ { next }
    {
      line = cont $0
      if (sub(/\\[[:space:]]*$/, "", line)) { cont = line " "; next }
      cont = ""
      n = split(line, w, /[[:space:]]+/)
      if (toupper(w[1]) == "FROM") {
        i = 2; while (w[i] ~ /^--/) i++
        if (toupper(w[i + 1]) == "AS") stage = w[i + 2]
      }
      if (stage != "") print stage, line
    }' "${RS_SRC}/Dockerfile"
}

@test "Dockerfile has no custom interfaces stage" {
  run dockerfile_stages
  echo "${output}"
  ! grep -q '^interfaces ' <<<"${output}"
}

@test "no stage COPYs --from=interfaces" {
  run dockerfile_lines_by_stage
  ! grep -qiE '^[^ ]+ [[:space:]]*COPY .*--from=interfaces([[:space:]]|$)' <<<"${output}"
}

@test "Dockerfile does not refer to /opt/interfaces_ws" {
  ! grep -qF /opt/interfaces_ws "${RS_SRC}/Dockerfile"
}

@test "a stage in devel's FROM chain COPYs interfaces.repos and interfaces.packages into /opt/interfaces/" {
  local chain lines s ok=0
  chain="$(stage_chain devel)"
  lines="$(dockerfile_lines_by_stage)"
  echo "devel chain: ${chain//$'\n'/ <- }"
  while read -r s; do
    grep -qE "^${s} [[:space:]]*COPY .*interfaces\.repos.*interfaces\.packages.*/opt/interfaces/?([[:space:]]|$)" <<<"${lines}" && ok=1
  done <<<"${chain}"
  [ "${ok}" -eq 1 ]
}

@test "a stage in devel's FROM chain runs interfaces-build on interfaces.repos and interfaces.packages into /opt/interfaces" {
  local chain lines s ok=0
  chain="$(stage_chain devel)"
  lines="$(dockerfile_lines_by_stage)"
  echo "devel chain: ${chain//$'\n'/ <- }"
  while read -r s; do
    grep -qE "^${s} [[:space:]]*RUN .*interfaces-build[[:space:]]+/opt/interfaces/interfaces\.repos[[:space:]]+/opt/interfaces/interfaces\.packages[[:space:]]+/opt/interfaces([[:space:]]|$)" <<<"${lines}" && ok=1
  done <<<"${chain}"
  [ "${ok}" -eq 1 ]
}
