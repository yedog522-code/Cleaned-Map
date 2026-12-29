#!/bin/sh
# Store only the revision being built. Never edit the source Info.plist.
set -eu
cd "$SRCROOT"
export GIT_OPTIONAL_LOCKS=0
output="$SCRIPT_OUTPUT_FILE_0"
metadata='{}'

if [ -e .git ] && head=$(git rev-parse --verify HEAD 2>/dev/null); then
    # --short=6 can produce more than six characters on a prefix collision.
    revision=$(printf '%s' "$head" | cut -c 1-6)
    modified=false
    if ! git diff --quiet --no-ext-diff "$head" -- Maps MapsWidgets Shared \
        Maps.xcodeproj/project.pbxproj project.yml Scripts/WriteGitRevision.sh; then
        modified=true
    fi
    metadata=$(printf '{"revision":"%s","hasLocalChanges":%s}' "$revision" "$modified")
fi

# A source export without Git must also replace any cached revision.
if [ ! -f "$output" ] || [ "$(cat "$output")" != "$metadata" ]; then
    printf '%s\n' "$metadata" > "$output"
fi
