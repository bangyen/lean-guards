#!/bin/bash

# Search for unsqueezed 'simp' variants in the source directories.
# This script encourages explicit squeeze tactics for better performance and stability.

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh" || exit 1
require_git_repo

CANDIDATES=$(lean_grep -nE '(^|[^a-zA-Z0-9_])(d?simp_all|d?simp|simpa)!?([^a-zA-Z0-9_]|$)') || exit 1

# Blank out every acceptable use, then flag the line if a simp is still left.
# Judging whole lines instead would let `simp only` excuse a bare `simp` beside
# it. A `no_squeeze` marker still exempts its whole line.
MATCHES=$(awk '
    /no_squeeze/ { next }
    {
        code = $0
        sub(/^[^:]*:[0-9]+:/, "", code)
        gsub(/@[[][^]]*[]]/, " ", code)
        gsub(/attribute[[:space:]]*[[][^]]*[]]/, " ", code)
        gsub(/[[]-?simp[]]/, " ", code)
        gsub(/trace[.][A-Za-z0-9_.]*/, " ", code)
        gsub(/(d?simp_all|d?simp|simpa)!?[?]/, " ", code)
        # Options may sit before `only`: `+arith`, `-zeta`, `(disch := tac)`.
        gsub(/(d?simp_all|d?simp|simpa)!?([[:space:]]+([+-][A-Za-z0-9_.]+|[(]([^()]|[(][^()]*[)])*[)]))*[[:space:]]+only/, " ", code)
        if (code ~ /(^|[^a-zA-Z0-9_])(d?simp_all|d?simp|simpa)!?([^a-zA-Z0-9_]|$)/) print
    }
' <<< "$CANDIDATES")

if [ -n "$MATCHES" ]; then
    echo "ERROR: Found unsqueezed 'simp' variants in source directories."
    echo "Replace with 'simp only' or 'simp?' to improve proof stability."
    echo "$MATCHES"
    exit 1
fi

echo "✓ No unsqueezed simp variants found."
exit 0
