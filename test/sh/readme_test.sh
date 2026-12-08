#!/bin/sh
# Checks README.md of object_pose (object_pose#1): what the node does, its
# ports, parameters with their defaults, its limits, its failures and how
# to develop it.
# Run: docker run --rm -v "$PWD":/w -w /w alpine:3.20 sh test/sh/readme_test.sh
# POSIX sh + busybox grep/awk only. Prints FAIL lines, then PASS or FAILED.

DOC="${DOC:-README.md}"
failures=0

fail() {
	echo "FAIL: $*"
	failures=$((failures + 1))
}

# Body of section "## <title>": lines after the heading up to the next
# "## " heading (deeper headings belong to the section).
section() {
	awk -v want="## $1" '
		/^## / { insec = ($0 == want); next }
		insec
	' "$DOC"
}

has_heading() {
	grep -qxF "## $1" "$DOC"
}

# need_in <section> <fixed string>...: each string appears in the section.
need_in() {
	sec=$1
	shift
	if ! has_heading "$sec"; then
		fail "missing heading '## $sec'"
		return
	fi
	body=$(section "$sec")
	for s in "$@"; do
		printf '%s\n' "$body" | grep -qF -e "$s" ||
			fail "section '## $sec' does not mention '$s'"
	done
}

if [ ! -f "$DOC" ]; then
	fail "$DOC does not exist"
	echo "FAILED: $failures check(s) failed"
	exit 1
fi

# --- 1. title ----------------------------------------------------------------
first=$(grep -m1 '^# ' "$DOC")
[ "$first" = "# object_pose" ] || fail "title is '$first', want '# object_pose'"

# --- 2. purpose ----------------------------------------------------------------
need_in '用途' 'ObjectGeometryArray' 'ObjectPoseArray'

# --- 3. ports ------------------------------------------------------------------
need_in '輸入輸出' \
	'~/input/geometry' \
	'~/output/pose' \
	'ObjectGeometryArray' \
	'ObjectPoseArray'

# --- 4. parameters and their defaults -------------------------------------------
need_in '參數' \
	'orientation.method' \
	'orientation.normal_facing' \
	'min_points' \
	'config/object_pose.param.yaml'
# param_default <name> <default>: one line of the section names both.
param_default() {
	has_heading '參數' || return
	section '參數' | grep -F -e "$1" | grep -qE "(^|[^0-9A-Za-z_])$2([^0-9A-Za-z_]|$)" ||
		fail "section '## 參數' has no line giving $1 with its default $2"
}
param_default 'orientation.method' 'normal_reference_x'
param_default 'orientation.normal_facing' 'toward_camera'
param_default 'min_points' '3'

# --- 5. limits ------------------------------------------------------------------
# The rotation about the normal cannot be determined from one plane.
need_in '限制' '繞法向量' '無法'

# --- 6. failures ----------------------------------------------------------------
need_in '失敗' 'min_points' 'TooFewPoints' 'DegenerateNormal' 'NonFiniteCentroid'

# --- 7. development ---------------------------------------------------------------
need_in '開發' 'just test' 'just lint' 'Docker'
if has_heading '開發'; then
	# The interim layout before the template import is gone.
	for old in 'Dockerfile.dev' 'object_pose_core'; do
		section '開發' | grep -qF -e "$old" &&
			fail "section '## 開發' still mentions '$old'"
	done
fi

# --- 8. privacy -------------------------------------------------------------------
# No absolute home paths.
for pat in '/home/' '/Users/' '/root/'; do
	if grep -qF "$pat" "$DOC"; then
		fail "$DOC contains a home path ('$pat'): $(grep -nF "$pat" "$DOC" | head -n 3)"
	fi
done

# --- result ---------------------------------------------------------------------------------
if [ "$failures" -ne 0 ]; then
	echo "FAILED: $failures check(s) failed"
	exit 1
fi
echo "PASS"
exit 0
