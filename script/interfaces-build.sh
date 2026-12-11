#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "usage: interfaces-build <repos file> <packages file> [<workspace>]" >&2
  exit 2
}

die() {
  echo "interfaces-build: $*" >&2
  exit 1
}

(($# >= 2 && $# <= 3)) || usage
repos_file="$1"
packages_file="$2"
ws="${3:-/opt/interfaces}"

[[ -f "${repos_file}" ]] || die "repos file not found: ${repos_file}"
[[ -f "${packages_file}" ]] || die "packages file not found: ${packages_file}"

entries="$(
  python3 - "${repos_file}" <<'EOF'
import sys
import yaml

path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    doc = yaml.safe_load(f)
if doc is None:
    sys.exit(0)
repos = doc.get("repositories") if isinstance(doc, dict) else None
if repos is None:
    sys.exit(0)
if not isinstance(repos, dict):
    sys.exit(f"{path}: 'repositories' must be a mapping")
for name, spec in repos.items():
    if not isinstance(spec, dict):
        sys.exit(f"{path}: entry {name}: must be a mapping")
    fields = [str(spec.get(k) or "") for k in ("type", "url", "version")]
    print("\x1f".join([str(name)] + fields))
EOF
)" || die "cannot read ${repos_file}"

mapfile -t packages < <(sed -e 's/#.*//' -e 's/[[:space:]]//g' "${packages_file}" | grep -v '^$' || true)

while IFS=$'\x1f' read -r name type url version; do
  [[ -n "${name}" ]] || continue
  [[ "${type}" == git ]] || die "entry ${name}: type must be git, got '${type}'"
  [[ -n "${url}" ]] || die "entry ${name}: no url"
  [[ -n "${version}" ]] || die "entry ${name}: no version (pin it to a tag)"
  tags="$(cd / && git ls-remote --tags --refs "${url}")" ||
    die "entry ${name}: cannot list the tags of ${url}"
  cut -f2 <<<"${tags}" | grep -xF -- "refs/tags/${version}" >/dev/null ||
    die "entry ${name}: version ${version} is not a tag of ${url} (a branch or commit is not a pin; use a tag)"
done <<<"${entries}"

if [[ -n "${entries}" && ${#packages[@]} -eq 0 ]]; then
  die "${packages_file} lists no packages, but ${repos_file} imports repositories: list the packages to build"
fi

mkdir -p "${ws}/src"
if [[ -n "${entries}" ]]; then
  vcs import --input "${repos_file}" "${ws}/src"
fi

set +u
# shellcheck disable=SC1090
source "/opt/ros/${ROS_DISTRO:?ROS_DISTRO is not set}/setup.bash"
set -u

export COLCON_LOG_PATH="${ws}/log"
cd "${ws}"

mapfile -t pkg_dirs < <(find "${ws}/src" -name package.xml -type f -printf '%h\n' | sort -u)
path_args=(--paths "${ws}/src")
if ((${#pkg_dirs[@]} > 0)); then
  path_args=(--paths "${pkg_dirs[@]}")
fi

if ((${#packages[@]} > 0)); then
  listed="$(colcon list "${path_args[@]}" --names-only)" ||
    die "colcon list failed in ${ws}/src"
  mapfile -t found <<<"${listed}"
  missing=()
  for p in "${packages[@]}"; do
    printf '%s\n' "${found[@]}" | grep -qx -- "${p}" || missing+=("${p}")
  done
  if ((${#missing[@]} > 0)); then
    die "${packages_file} lists packages not in the sources of ${repos_file}: ${missing[*]}"
  fi
fi

select_args=()
if ((${#packages[@]} > 0)); then
  select_args=(--packages-up-to "${packages[@]}")
fi
colcon build \
  "${path_args[@]}" \
  --build-base "${ws}/build" \
  --install-base "${ws}/install" \
  --event-handlers console_direct+ \
  "${select_args[@]}"
