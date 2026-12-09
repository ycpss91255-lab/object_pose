#!/bin/sh

DOC="${DOC:-README.md}"
failures=0

fail() {
	echo "FAIL: $*"
	failures=$((failures + 1))
}

section() {
	awk -v want="## $1" '
		/^## / { insec = ($0 == want); next }
		insec
	' "$DOC"
}

has_heading() {
	grep -qxF "## $1" "$DOC"
}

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

first=$(grep -m1 '^# ' "$DOC")
[ "$first" = "# object_pose" ] || fail "title is '$first', want '# object_pose'"

need_in '用途' 'ObjectGeometryArray' 'ObjectPoseArray'

need_in '輸入輸出' \
	'~/input/geometry' \
	'~/output/pose' \
	'ObjectGeometryArray' \
	'ObjectPoseArray'

need_in '參數' \
	'orientation.method' \
	'orientation.normal_facing' \
	'min_points' \
	'config/object_pose.param.yaml'
param_default() {
	has_heading '參數' || return
	section '參數' | grep -F -e "$1" | grep -qE "(^|[^0-9A-Za-z_])$2([^0-9A-Za-z_]|$)" ||
		fail "section '## 參數' has no line giving $1 with its default $2"
}
param_default 'orientation.method' 'normal_reference_x'
param_default 'orientation.normal_facing' 'toward_camera'
param_default 'min_points' '3'

need_in '限制' '繞法向量' '無法'

need_in '失敗' 'min_points' 'TooFewPoints' 'DegenerateNormal' 'NonFiniteCentroid'

need_in '開發' 'just test' 'just lint' 'Docker'
if has_heading '開發'; then
	for old in 'Dockerfile.dev' 'object_pose_core'; do
		section '開發' | grep -qF -e "$old" &&
			fail "section '## 開發' still mentions '$old'"
	done
fi

for pat in '/home/' '/Users/' '/root/'; do
	if grep -qF "$pat" "$DOC"; then
		fail "$DOC contains a home path ('$pat'): $(grep -nF "$pat" "$DOC" | head -n 3)"
	fi
done

if [ "$failures" -ne 0 ]; then
	echo "FAILED: $failures check(s) failed"
	exit 1
fi
echo "PASS"
exit 0
