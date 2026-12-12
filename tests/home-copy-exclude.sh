#!/usr/bin/env bash
# rsync honours every pattern in scripts/home-copy.exclude, and no pattern
# reaches past what it names. Seeds a home with one file under each pattern and
# one under each near miss, copies it with the installer's exclude file, and
# checks which landed. No VM: the patterns are rsync's to interpret, not the
# installer's; tests/install-host-vm.sh proves the installer passes the file.
#
# usage: tests/home-copy-exclude.sh
set -euo pipefail

repo=$(git rev-parse --show-toplevel)
excludes="$repo/scripts/home-copy.exclude"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

[ -f "$excludes" ] || fail "no exclude file at $excludes"

# A pattern's seed path: unanchored, with ** standing for one project directory.
dropped=()
while IFS= read -r pattern; do
    case $pattern in '' | '#'*) continue ;; esac
    path=${pattern#/}
    path=${path//\*\*/project}
    dropped+=("${path}dropped")
done <"$excludes"
[ "${#dropped[@]}" -gt 0 ] || fail "the exclude file names no patterns"

# Paths beside an excluded one that the new laptop needs.
kept=(
    .vscode/extensions/some.extension/node_modules/kept
    .local/share/cargo/bin/kept
    .local/share/mise/shims/kept
    .local/share/nvim/lazy/kept
    .config/Code/User/kept
    OpenCloud/project/node_modules/kept
)

for path in "${dropped[@]}" "${kept[@]}"; do
    mkdir -p "$work/home/$(dirname "$path")"
    echo "$path" >"$work/home/$path"
done

rsync -a --exclude-from="$excludes" "$work/home/" "$work/copy/"

for path in "${dropped[@]}"; do
    if [ -e "$work/copy/$path" ]; then fail "$path was copied"; fi
done
for path in "${kept[@]}"; do
    [ -e "$work/copy/$path" ] || fail "$path was left behind"
done
echo "PASS: ${#dropped[@]} pattern(s) left behind, ${#kept[@]} neighbour(s) copied"
