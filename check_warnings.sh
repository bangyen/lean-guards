#!/bin/bash

# Check that this project builds without warnings of its own.
#
# `lake --wfail build` also fails on warnings in dependencies, which the project
# cannot fix. This runs it and forgives a module only if its source is found in
# .lake/packages. Whatever cannot be placed there counts against the project.
#
# It needs a Lean toolchain, which is why check_all.sh does not run it.

set -euo pipefail

if ! command -v lake > /dev/null; then
    echo "ERROR: lake not found; the warnings check needs a Lean toolchain."
    exit 1
fi

# Build first, so that below only warnings can be at fault.
if ! out="$(lake build 2>&1)"; then
    printf '%s\n' "$out"
    echo "Build failed."
    exit 1
fi

if out="$(lake --wfail build 2>&1)"; then
    echo "✓ The build has no warnings."
    exit 0
fi

# Lake ends with a list of what logged a warning, one "- Module.Name" a line.
targets="$(sed -n '/^Some required targets logged failures:/,$ s/^- //p' <<< "$out")"
if [[ -z "$targets" ]]; then
    printf '%s\n' "$out"
    echo "Build failed, and Lake did not say which modules were at fault."
    exit 1
fi

in_dependency() {
    local file="${1//.//}.lean"
    [[ ! -e "$file" ]] && compgen -G ".lake/packages/*/${file}" > /dev/null
}

own=()
forgiven=0
while IFS= read -r target; do
    if in_dependency "$target"; then
        forgiven=$((forgiven + 1))
    else
        own+=("$target")
    fi
done <<< "$targets"

if [[ ${#own[@]} -gt 0 ]]; then
    printf '%s\n' "$out"
    echo "ERROR: Warnings in this project:"
    printf '  %s\n' "${own[@]}"
    exit 1
fi

echo "✓ The build has no warnings of its own (ignored ${forgiven} modules in dependencies)."
