#!/bin/sh
# The shared Maps scheme captures the revision before Copy Bundle Resources.
set -eu
cd "$SRCROOT"
export GIT_OPTIONAL_LOCKS=0
mkdir -p "$DERIVED_FILE_DIR"
output="$DERIVED_FILE_DIR/MapsGitRevision.json"
metadata='{}'

# Check the inputs Xcode will actually compile, including staged and new files.
matches_sources() {
    repo=$1
    commit=$2
    set -- Maps MapsWidgets Shared MapsTests Maps.xcodeproj/project.pbxproj \
        Maps.xcodeproj/xcshareddata/xcschemes/Maps.xcscheme Scripts/WriteGitRevision.sh project.yml
    # Keep paths relative to the sources, even when the checkout is nested.
    git --git-dir="$repo/.git" --work-tree="$SRCROOT" diff --quiet --no-ext-diff "$commit" -- "$@" || return 1
    extra=$(git --git-dir="$repo/.git" --work-tree="$SRCROOT" ls-files --others --exclude-standard -- "$@") || return 1
    [ -z "$extra" ]
}

if [ -e .git ] && head=$(git rev-parse --verify HEAD 2>/dev/null); then
    modified=false
    if ! matches_sources "$SRCROOT" "$head"; then
        modified=true
        # A separate local checkout can hold commits pending integration.
        # Use its revision only for an exact match descended from this HEAD.
        localRepo="$SRCROOT/.build/Maps-Local"
        if [ -d "$localRepo/.git" ] &&
            candidate=$(git -C "$localRepo" rev-parse --verify HEAD 2>/dev/null) &&
            git -C "$localRepo" merge-base --is-ancestor "$head" "$candidate" &&
            matches_sources "$localRepo" "$candidate"; then
            head=$candidate
            modified=false
        fi
    fi
    revision=$(printf '%s' "$head" | cut -c 1-6)
    metadata=$(printf '{"revision":"%s","hasLocalChanges":%s}' "$revision" "$modified")
fi

# Always replace stale metadata, including when building an export without Git.
if [ ! -f "$output" ] || [ "$(cat "$output")" != "$metadata" ]; then
    printf '%s\n' "$metadata" > "$output"
fi
