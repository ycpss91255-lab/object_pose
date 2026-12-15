#!/usr/bin/env bats

setup() {
  load test_helper
}

readme_section() {
  awk -v heading="## $1" '
    $0 == heading { found = 1; next }
    found && /^## / { exit }
    found { print }
    END { if (!found) exit 1 }
  ' "${RS_SRC}/README.md"
}

@test "README singularity: NearSingular is absent from failures" {
  local section
  section="$(readme_section 失敗)"
  grep -F DegenerateNormal <<<"${section}"
  [[ "${section}" != *NearSingular* ]]
}

@test "README singularity: both tilt rows keep output and mark angles below 12 degrees" {
  local section method
  section="$(readme_section 適用範圍)"
  for method in normal_reference_x shortest_arc; do
    awk -F '|' -v method="${method}" '
      /傾角/ && index($2, method) && $6 ~ /12°/ && $6 ~ /照樣輸出並標記/ { found = 1 }
      END { exit !found }
    ' <<<"${section}"
  done
}

@test "README singularity: downstream must never rely on rotation about the normal" {
  local section
  section="$(readme_section 限制)"
  grep -F '繞法向量的旋轉' <<<"${section}"
  grep -F '不保證有意義' <<<"${section}"
  grep -F '下游不得依賴' <<<"${section}"
}
