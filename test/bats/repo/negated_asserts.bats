#!/usr/bin/env bats

setup() {
  load test_helper
}

negated_asserts() {
  cd "$1" || return 1
  python3 - <<'PY'
import re
from pathlib import Path


def commands(path):
    delimiter = None
    command = ""
    for number, line in enumerate(path.read_text().splitlines(), 1):
        if delimiter:
            if line.lstrip("\t") == delimiter:
                delimiter = None
            continue
        if not command:
            start = number
        command += line
        if command.endswith("\\"):
            command = command[:-1]
            continue
        heredoc = re.search(r"""(?<!<)<<-?\s*['"]?(\w+)""", command)
        if heredoc:
            delimiter = heredoc[1]
        yield start, command.strip()
        command = ""


guard = re.compile(r"\|\|\s*(?:\{.*[; ]\s*)?(?:false|fail\b.*|(?:return|exit)\s+[1-9]\d*)\s*;?\s*\}?$")
for path in sorted(Path("test").rglob("*.bats")):
    if "fixtures" in path.parts:
        continue
    active = False
    pending = None
    for number, command in commands(path):
        if not command or command.startswith("#"):
            continue
        if command.startswith("@test "):
            active = True
            pending = None
            continue
        if command == "}":
            active = False
        if not active:
            continue
        if pending:
            print(f"{path}:{pending}")
        pending = number if re.match(r"!\s", command) and not guard.search(command) else None
PY
}

@test "negated assertions before the last command must explicitly fail" {
  run negated_asserts "$RS_SRC"
  echo "$output"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "negated assertion scanner reports only unguarded nonfinal commands" {
  local root="$BATS_TEST_TMPDIR"
  mkdir -p "$root/test/fixtures"
  printf '%s\n' \
    '@test "sample" {' \
    '  ! grep -q bad "$file"' \
    '  ! grep -q other \' \
    '    "$file"' \
    '  ! grep -q guarded "$file" || false' \
    '  ! grep -q guarded "$file" || { echo bad; false; }' \
    '  run ! grep -q safe "$file"' \
    '  cat <<EOF' \
    '  ! ignored' \
    'EOF' \
    '  ! grep -q final "$file"' \
    '' \
    '}' >"$root/test/sample.bats"
  cp "$root/test/sample.bats" "$root/test/fixtures/ignored.bats"
  run negated_asserts "$root"
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$output" = $'test/sample.bats:2\ntest/sample.bats:3' ]
}
