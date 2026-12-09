#!/usr/bin/env bats

setup() {
  load test_helper
  CHECKER="${RS_SRC}/script/lint/no_comments.py"
  FIXTURE="${BATS_TEST_TMPDIR}/repo"
  mkdir -p "${FIXTURE}"
  git -C "${FIXTURE}" init -q
}

fixture_file() {
  mkdir -p "$(dirname "${FIXTURE}/$1")"
  cat >"${FIXTURE}/$1"
  git -C "${FIXTURE}" add -- "$1"
}

@test "the repo has no comments outside .base" {
  run python3 "${CHECKER}" "${RS_SRC}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "rust line, doc and inner doc comments are reported with file and line" {
  fixture_file src/lib.rs <<'EOF'
//! crate doc
/// item doc
fn a() {}
// note
fn b() {} // trailing
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"src/lib.rs:1:"* ]]
  [[ "${output}" == *"src/lib.rs:2:"* ]]
  [[ "${output}" == *"src/lib.rs:4:"* ]]
  [[ "${output}" == *"src/lib.rs:5:"* ]]
  [[ "${output}" != *"src/lib.rs:3:"* ]]
}

@test "rust block comments are reported" {
  fixture_file src/lib.rs <<'EOF'
fn a() {}
/* block
   comment */
fn b() {}
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"src/lib.rs:2:"* ]]
}

@test "rust slashes inside strings, raw strings and chars are not comments" {
  fixture_file src/lib.rs <<'EOF'
#![allow(missing_docs)]
#[derive(Debug)]
struct S;
const U: &str = "https://example.com/a//b";
const R: &str = r#"a // "b" c"#;
const C: char = '/';
const E: char = '\'';
fn f<'a>(x: &'a str) -> &'a str { x }
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "hash comments in shell, yaml, toml and Dockerfile are reported" {
  fixture_file a.sh <<'EOF'
#!/usr/bin/env bash
# note
echo hi # trailing
EOF
  fixture_file b.yaml <<'EOF'
# note
key: value # trailing
EOF
  fixture_file c.toml <<'EOF'
# note
[pkg]
EOF
  fixture_file Dockerfile <<'EOF'
# syntax=docker/dockerfile:1
# note
FROM scratch
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"a.sh:2:"* ]]
  [[ "${output}" == *"a.sh:3:"* ]]
  [[ "${output}" == *"b.yaml:1:"* ]]
  [[ "${output}" == *"b.yaml:2:"* ]]
  [[ "${output}" == *"c.toml:1:"* ]]
  [[ "${output}" == *"Dockerfile:2:"* ]]
  [[ "${output}" != *"a.sh:1:"* ]]
  [[ "${output}" != *"Dockerfile:1:"* ]]
}

@test "python hash comments are reported" {
  fixture_file p.py <<'EOF'
#!/usr/bin/env python3
x = "#not"
y = 1  # note
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"p.py:3:"* ]]
  [[ "${output}" != *"p.py:1:"* ]]
  [[ "${output}" != *"p.py:2:"* ]]
}

@test "xml comments are reported" {
  fixture_file l.launch.xml <<'EOF'
<launch>
  <!-- note -->
</launch>
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"l.launch.xml:2:"* ]]
}

@test "tool directives, SPDX and shebang are allowed" {
  fixture_file a.sh <<'EOF'
#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# shellcheck disable=SC2016
echo '$x'
EOF
  fixture_file Dockerfile <<'EOF'
# syntax=docker/dockerfile:1
# hadolint ignore=DL3008
FROM scratch
EOF
  fixture_file src/lib.rs <<'EOF'
// SPDX-License-Identifier: Apache-2.0
fn a() {}
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "an explanation after a lint directive is reported" {
  fixture_file a.sh <<'EOF'
# shellcheck disable=SC2016 # why
echo '$x'
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"a.sh:1:"* ]]
}

@test "hash inside strings, heredocs, urls and parameter expansions is not a comment" {
  fixture_file a.sh <<'OUTER'
#!/usr/bin/env bash
echo "a # b" 'c # d'
echo "${#arr[@]}" "${v#pre}" "$#"
curl https://example.com/x#frag
cat <<EOF
# heredoc line
EOF
cat <<-'END'
	# indented heredoc line
	END
echo \# escaped
OUTER
  fixture_file w.yaml <<'EOF'
url: https://example.com/x#frag
q: "a # b"
s: 'it''s # here'
note: don't#split
run: |
  echo "x # y"
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "files under .base and symlinks are skipped" {
  fixture_file .base/x.sh <<'EOF'
# vendored note
EOF
  ln -s .base/x.sh "${FIXTURE}/link.sh"
  git -C "${FIXTURE}" add link.sh
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "template marker lines are allowed and the managed block between begin and end is skipped" {
  fixture_file .gitattributes <<'EOF'
# managed by template: line endings begin (do not remove)
# explanation inside the block
* text=auto eol=lf
# managed by template: line endings end (do not remove)
# repo note after the block
EOF
  fixture_file .dockerignore <<'EOF'
# managed by template (do not remove)
target
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *".gitattributes:5:"* ]]
  [[ "${output}" != *".gitattributes:1:"* ]]
  [[ "${output}" != *".gitattributes:2:"* ]]
  [[ "${output}" != *".gitattributes:4:"* ]]
  [[ "${output}" != *".dockerignore:"* ]]
}

@test "a template begin marker without an end marker skips nothing" {
  fixture_file .gitattributes <<'EOF'
# managed by template: line endings begin (do not remove)
# explanation with no end marker
* text=auto eol=lf
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *".gitattributes:2:"* ]]
  [[ "${output}" != *".gitattributes:1:"* ]]
}

@test "param_lint fixtures are excluded" {
  fixture_file test/fixtures/param_lint/clean/a.rs <<'EOF'
// fixture comment
fn a() {}
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "python module, class and function docstrings are reported" {
  fixture_file p.py <<'EOF'
"""module doc"""


class K:
    """class doc"""


def f():
    """function doc"""
    x = """not a docstring"""
    return x
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"p.py:1:"* ]]
  [[ "${output}" == *"p.py:5:"* ]]
  [[ "${output}" == *"p.py:9:"* ]]
  [[ "${output}" != *"p.py:10:"* ]]
}

@test "exact lint directive forms are allowed" {
  fixture_file a.sh <<'EOF'
#!/usr/bin/env bash
# shellcheck disable=SC2016
# shellcheck source=script/x.sh
# shellcheck shell=bash
# shellcheck enable=require-variable-braces
# shellcheck source-path=SCRIPTDIR
echo '$x'
EOF
  fixture_file Dockerfile <<'EOF'
# hadolint ignore=DL3008
# hadolint global ignore=DL3006
# hadolint shell=bash
FROM scratch
EOF
  fixture_file y.yaml <<'EOF'
# yamllint disable-line
key: value
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "prose that starts with a lint tool name is reported" {
  fixture_file a.sh <<'EOF'
# shellcheck runs in CI
# shellcheck disable
# shellcheck disable=
echo hi
EOF
  fixture_file Dockerfile <<'EOF'
# hadolint tracks the base image
# hadolint ignore
FROM scratch
EOF
  fixture_file y.yaml <<'EOF'
# yamllint is strict here
key: value
EOF
  run python3 "${CHECKER}" "${FIXTURE}"
  echo "${output}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"a.sh:1:"* ]]
  [[ "${output}" == *"a.sh:2:"* ]]
  [[ "${output}" == *"a.sh:3:"* ]]
  [[ "${output}" == *"Dockerfile:1:"* ]]
  [[ "${output}" == *"Dockerfile:2:"* ]]
  [[ "${output}" == *"y.yaml:1:"* ]]
}
