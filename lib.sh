#!/bin/bash

# Helpers shared by the guards. Sourced, not run.

# Regex for the attributes and modifiers that may precede a declaration keyword
# on its line, such as `@[simp] private noncomputable `. Written without
# backslashes so it means the same to `git grep -E` and to `awk -v`.
# shellcheck disable=SC2034
DECL_PREFIX='((@[[]([^][]|[[][^]]*[]])*[]][[:space:]]*)|((private|protected|public|noncomputable|unsafe|partial|nonrec|meta|local|scoped)[[:space:]]+))*'

# The guards find files through git. When git fails they see no files, which
# looks identical to a clean repository, so stop instead.
require_git_repo() {
    if [[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" != true ]]; then
        echo "ERROR: not inside a git work tree; the guards find Lean files through git."
        exit 1
    fi
}

# `git grep` over the Lean files. Succeeds when nothing matches (git's status 1)
# and fails only on a real error, so callers can write `$(lean_grep ...) || exit 1`.
lean_grep() {
    local code=0
    git grep "$@" -- '*.lean' || code=$?
    if [[ $code -gt 1 ]]; then
        echo "ERROR: git grep failed with status ${code}." >&2
        return "$code"
    fi
    return 0
}
