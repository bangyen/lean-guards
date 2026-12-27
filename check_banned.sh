#!/bin/bash

# Search for banned proof/lint bypass markers in Lean source files.
# This script fails if any banned pattern is found.
#
# Patterns match whole words only. As bare substrings they fired on ordinary
# names that merely contain a banned word -- `partialOrder` tripped `partial`,
# `axiomatic` tripped `axiom` -- and a guard that rejects valid code gets
# worked around. Comments are ignored for the same reason, except by `nolint`,
# which is itself written in a comment.

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh" || exit 1
require_git_repo

CODE=$(lean_code) || exit 1

check_pattern() {
    local pattern="$1"
    local message="$2"

    local matches
    if [ "$pattern" = "nolint" ]; then
        matches=$(lean_grep -nwE "$pattern") || exit 1
    else
        matches=$(match_code "(^|[^A-Za-z0-9_])(${pattern})([^A-Za-z0-9_]|$)" <<< "$CODE") || exit 1
    fi

    if [ -n "$matches" ]; then
        echo "ERROR: Found banned pattern: ${pattern}"
        echo "$message"
        echo "$matches"
        return 1
    fi

    return 0
}

if ! check_pattern "sorry" "Replace 'sorry' with complete proofs."; then
    exit 1
fi

if ! check_pattern "sorryAx" "Replace 'sorryAx' with complete proofs; it is what 'sorry' expands to."; then
    exit 1
fi

if ! check_pattern "admit" "Replace 'admit' with complete proofs."; then
    exit 1
fi

if ! check_pattern "axiom" "Replace 'axiom' declarations with complete theorems."; then
    exit 1
fi

if ! check_pattern "nolint" "Remove 'nolint' suppressions and resolve the underlying lint issues."; then
    exit 1
fi

if ! check_pattern "set_option" "Remove file-level 'set_option' directives."; then
    exit 1
fi

if ! check_pattern "partial" "Remove 'partial' declarations and prove termination."; then
    exit 1
fi

if ! check_pattern "unsafe" "Remove 'unsafe' declarations."; then
    exit 1
fi

# Kernel-trust escapes: these make a proof depend on compiled code or an
# unchecked implementation rather than on the kernel.
if ! check_pattern "native_decide" "Replace 'native_decide' with 'decide' or an explicit proof; it trusts the compiler."; then
    exit 1
fi

# The same escape spelled as an option: `decide +native`, or the older
# `decide (config := { native := true })`.
if ! check_pattern "(decide[[:space:]]*)?[+]native|native[[:space:]]*:=[[:space:]]*true" "Remove the 'native' option from 'decide'; it trusts the compiler."; then
    exit 1
fi

if ! check_pattern "implemented_by" "Remove '@[implemented_by]'; it swaps in unverified code."; then
    exit 1
fi

if ! check_pattern "extern" "Remove '@[extern]' declarations; they trust foreign code."; then
    exit 1
fi

echo "✓ No banned keywords found in Lean source files."
exit 0
