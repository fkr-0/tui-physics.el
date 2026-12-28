#!/usr/bin/env bash
# Check that every place naming the release version agrees and is valid.
# On a tag build, the tag must be "v" followed by that version.
set -euo pipefail

fail() { echo "error: $*" >&2; exit 1; }

number='(0|[1-9][0-9]*)'
semver="^$number\.$number\.$number\$"

version=$(sed -n 's/^;; Version: *//p' tui-physics.el)
[[ $version =~ $semver ]] || fail "'$version' in tui-physics.el is not MAJOR.MINOR.PATCH"

widgets=$(sed -n 's/^ *:version "\(.*\)"$/\1/p' tui-physics-widgets.el)
[[ $widgets == "$version" ]] || fail "tui-physics-widgets.el has '$widgets', expected '$version'"

releases=$(sed -n 's/^## \[\([^]]*\)\] - [0-9]\{4\}-[0-9][0-9]-[0-9][0-9]$/\1/p' CHANGELOG.md)
while read -r release; do
  [[ $release =~ $semver ]] || fail "CHANGELOG.md release '$release' is not MAJOR.MINOR.PATCH"
done <<< "$releases"
[[ $releases == "$(sort -Vru <<< "$releases")" ]] || fail "CHANGELOG.md releases are not unique and newest first"
[[ $(head -n1 <<< "$releases") == "$version" ]] || fail "newest dated CHANGELOG.md release is not $version"

if [[ ${GITHUB_REF_TYPE:-} == tag && $GITHUB_REF_NAME != "v$version" ]]; then
  fail "tag $GITHUB_REF_NAME does not match version $version"
fi
echo "version $version is consistent"
