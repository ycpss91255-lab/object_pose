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
            if line.lstrip().startswith("#"):
                continue
            start = number
            indent = len(line) - len(line.lstrip())
        command += line
        if command.endswith("\\"):
            command = command[:-1]
            continue
        heredoc = re.search(r"""(?<!<)<<-?\s*(?:'([^']+)'|"([^"]+)"|\\?([A-Za-z_][\w-]*))""", command)
        if heredoc:
            delimiter = next(filter(None, heredoc.groups()))
        elif command.rstrip().endswith(("|", "&&")):
            command = command.rstrip() + " "
            continue
        yield start, indent, command.strip()
        command = ""


guard = re.compile(r"\|\|\s*(?:\{(?:.*;)?\s*)?(?:false|fail\b.*|(?:return|exit)\s+[1-9]\d*)\s*;?\s*\}?$")
opener = re.compile(r"@test\s|(?:function\s+)?[\w:.-]+\s*\(\)")
for path in sorted([*Path("test").rglob("*.bats"), *Path("test").rglob("*.bash")]):
    if "fixtures" in path.parts:
        continue
    closing = None
    pending = None
    for number, indent, command in commands(path):
        if not command:
            continue
        if closing is None:
            if opener.match(command) and not command.endswith("}"):
                closing = indent
                pending = None
            continue
        if command == "}" and indent == closing:
            closing = None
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

@test "negated assertion scanner keeps scanning past nested blocks and into helper functions" {
  local root="$BATS_TEST_TMPDIR"
  mkdir -p "$root/test"
  printf '%s\n' \
    '@test "blocks" {' \
    '  {' \
    '    true' \
    '  }' \
    '  inner() {' \
    '    true' \
    '  }' \
    '  ! grep -q after_block "$file"' \
    '  echo $((1<<2))' \
    '  ! grep -q after_shift "$file"' \
    "  cat <<'END-DOC'" \
    '  ! ignored' \
    'END-DOC' \
    '  cat <<\EOF' \
    '  ! ignored' \
    'EOF' \
    '  ! grep -q after_heredoc "$file"' \
    '  ! grep -q word "$file" || { echo false; }' \
    '  ! grep -q word "$file" || true' \
    '  ! grep -q split "$file" ||' \
    '    false' \
    '  ! printf x |' \
    '    grep -q y' \
    '}' \
    'teardown() {' \
    '  ! grep -q in_teardown "$file"' \
    '  true' \
    '}' >"$root/test/sample.bats"
  printf '%s\n' \
    'helper()' \
    '{' \
    '  ! grep -q in_helper "$file"' \
    '  true' \
    '}' \
    'last() {' \
    '  ! grep -q final "$file"' \
    '}' >"$root/test/helper.bash"
  run negated_asserts "$root"
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$output" = $'test/helper.bash:3\ntest/sample.bats:8\ntest/sample.bats:10\ntest/sample.bats:17\ntest/sample.bats:18\ntest/sample.bats:19\ntest/sample.bats:26' ]
}
