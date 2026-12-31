#!/bin/sh
# Exercise the Xcode build pre-action with disposable repositories only.
set -eu
script="$(cd "$(dirname "$0")" && pwd)/WriteGitRevision.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export SRCROOT="$tmp/Maps Source" DERIVED_FILE_DIR="$tmp/Derived Sources"
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid
mkdir -p "$SRCROOT/Maps"
cd "$SRCROOT"
expect() {
    /bin/sh "$script"
    actual=$(cat "$DERIVED_FILE_DIR/MapsGitRevision.json")
    if [ "$actual" != "$1" ]; then
        printf 'Expected %s, got %s\n' "$1" "$actual" >&2
        exit 1
    fi
}

expect '{}'
git init -q
echo first > Maps/App.swift
git add Maps/App.swift
git -c commit.gpgSign=false commit -qm first
base=$(git rev-parse HEAD | cut -c1-6)
expect "{\"revision\":\"$base\",\"hasLocalChanges\":false}"
other=.build/Maps-Local
git clone -q --no-hardlinks . "$other"
echo second > "$other/Maps/App.swift"
git -C "$other" -c commit.gpgSign=false commit -qam second
tip=$(git -C "$other" rev-parse HEAD | cut -c1-6)
cp "$other/Maps/App.swift" Maps/App.swift
expect "{\"revision\":\"$tip\",\"hasLocalChanges\":false}"
echo draft > Maps/App.swift
expect "{\"revision\":\"$base\",\"hasLocalChanges\":true}"
git add Maps/App.swift
expect "{\"revision\":\"$base\",\"hasLocalChanges\":true}"
cp "$other/Maps/App.swift" Maps/App.swift
touch Maps/New.swift
expect "{\"revision\":\"$base\",\"hasLocalChanges\":true}"
mv Maps/New.swift "$tmp/New.swift"
expect "{\"revision\":\"$tip\",\"hasLocalChanges\":false}"
mkdir "$tmp/Export"
export SRCROOT="$tmp/Export"
expect '{}'
echo "Git revision tests passed"
