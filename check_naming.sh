#!/bin/bash

# Check that Lean declarations follow mathlib naming conventions.
# - def: lowerCamelCase (functions) or UpperCamelCase (properties/types)
# - structure/class/inductive: UpperCamelCase
# - theorem/lemma: snake_case (excluded from this check)
#
# This script specifically targets def, abbrev, structure, class, and inductive
# declarations that use snake_case, which is a common mathlib violation. It catches both
# lowercase-starting names (foo_bar) and capitalized snake_case (L_toy).

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh" || exit 1
require_git_repo

# Any attributes or modifiers may come first, and the name may be qualified:
# `Foo.bar_baz` is as much a violation as `bar_baz`.
CODE=$(lean_code) || exit 1
MATCHES=$(match_code "^[[:space:]]*${DECL_PREFIX}(class[[:space:]]+)?(def|abbrev|structure|class|inductive)[[:space:]]+(_root_[.])?([A-Za-z0-9']+[.])*[A-Za-z0-9']+_[A-Za-z0-9_]*" <<< "$CODE") || exit 1

if [ -n "$MATCHES" ]; then
    echo "ERROR: Found declarations that should be in camelCase but use snake_case."
    echo " - use lowerCamelCase for functions/values"
    echo " - use UpperCamelCase for structures/classes/properties"
    echo "$MATCHES"
    exit 1
fi

echo "✓ All targeted declarations follow camelCase naming conventions."
exit 0
