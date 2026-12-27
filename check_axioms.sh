#!/bin/bash

# Check that every declaration rests on Lean's standard axioms only.
#
# The other guards read source text; this one asks Lean what each compiled
# declaration depends on, so it also catches a `sorry` or `native_decide` that
# arrives through a macro or a dependency. It needs a built project (`lake
# build`), which is why check_all.sh does not run it.
#
# Lean discards each `example` after checking it, so those are not covered; the
# text guards still are the check on them.
#
# It covers what the library roots import. check_import guarantees that is every
# file.

set -euo pipefail

GUARDS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib.sh
source "${GUARDS_DIR}/lib.sh" || exit 1

# This guard runs on its own, so it loads the settings check_all.sh would.
if [[ -f .guards.env ]]; then
    "${GUARDS_DIR}/check_config.sh" > /dev/null || { "${GUARDS_DIR}/check_config.sh"; exit 1; }
    # shellcheck disable=SC1091
    source .guards.env
fi

if ! command -v lake > /dev/null; then
    echo "ERROR: lake not found; the axiom check needs a Lean toolchain."
    exit 1
fi

load_search_roots

# Roots are directories; Lean wants module names.
if ! lake env lean --run "${GUARDS_DIR}/check_axioms.lean" "${SEARCH_ROOTS[@]//\//.}"; then
    echo "Axiom check failed. If a module could not be loaded, run 'lake build' first."
    exit 1
fi
