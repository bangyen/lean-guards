#!/bin/bash

# Test check_axioms.sh on small compiled projects. Separate from run_tests.sh
# because these cases need a Lean toolchain. Set LEAN_TOOLCHAIN to choose one,
# such as leanprover/lean4:v4.28.0.

set -uo pipefail

GUARDS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESULTS="$(mktemp -d)"
trap 'rm -rf "$RESULTS"' EXIT

# run_case <name> <accept|reject> <needle> <path> <body> [<path> <body>...]
# Writes a failure message to $RESULTS/<name>, or an empty file on success.
run_case() {
    local name="$1" outcome="$2" needle="$3"; shift 3
    local dir out code=0 message=""
    dir="$(mktemp -d)"
    printf 'name = "fixture"\ndefaultTargets = ["Fixture"]\n\n[[lean_lib]]\nname = "Fixture"\n' > "$dir/lakefile.toml"
    [[ -n "${LEAN_TOOLCHAIN:-}" ]] && printf '%s\n' "$LEAN_TOOLCHAIN" > "$dir/lean-toolchain"
    while [[ $# -gt 0 ]]; do
        mkdir -p "$dir/$(dirname "$1")"
        printf '%s\n' "$2" > "$dir/$1"
        shift 2
    done
    if [[ "$name" != not-built ]] && ! out="$(cd "$dir" && lake build 2>&1)"; then
        message="the fixture did not build:"$'\n'"$out"
    else
        out="$(cd "$dir" && "$GUARDS_DIR/check_axioms.sh" 2>&1)" || code=$?
        if [[ "$outcome" == accept && $code -ne 0 ]]; then
            message="expected a pass, but it was rejected:"$'\n'"$out"
        elif [[ "$outcome" == reject && $code -eq 0 ]]; then
            message="expected a rejection, but it passed:"$'\n'"$out"
        elif ! grep -qF -- "$needle" <<< "$out"; then
            message="wanted \"$needle\" in the output:"$'\n'"$out"
        fi
    fi
    rm -rf "$dir"
    printf '%s' "$message" > "$RESULTS/$name"
}

# The cases are independent and mostly wait on Lean, so run them together.
run_case standard accept "standard axioms only" \
    Fixture.lean 'theorem t (p : Prop) : p ∨ ¬p := Classical.em p' &

run_case sorry reject "Fixture: t" \
    Fixture.lean 'theorem t : 1 = 2 := sorry' &

run_case native reject "Fixture: t" \
    Fixture.lean 'theorem t : 10 * 10 = 100 := by native_decide' &

run_case native-option reject "Fixture: t" \
    Fixture.lean 'theorem t : 10 * 10 = 100 := by decide +native' &

# The text guards cannot see this one: no banned word appears beside `t`, and
# only the dependency is at fault.
run_case indirect reject "Fixture: t" \
    Fixture.lean $'import Fixture.Base\ntheorem t : 1 = 2 := base' \
    Fixture/Base.lean 'axiom base : 1 = 2' &

# Nor this: the name is assembled by a macro.
run_case macro reject "sorryAx" \
    Fixture.lean $'open Lean in\nmacro "done!" : term => `($(mkIdent (.mkSimple ("sorry" ++ "Ax"))) _ false)\ntheorem t : 1 = 2 := done!' &

run_case unused-axiom reject "Fixture: spare" \
    Fixture.lean 'axiom spare : 1 = 2' &

run_case empty reject "nothing to check" \
    Fixture.lean '-- no declarations' &

# A test library made only of `example`s has nothing to check, which is fine as
# long as another library does.
run_case examples-only accept "Tests has no named declarations" \
    lakefile.toml $'name = "fixture"\ndefaultTargets = ["Fixture", "Tests"]\n\n[[lean_lib]]\nname = "Fixture"\n\n[[lean_lib]]\nname = "Tests"' \
    Fixture.lean 'theorem t : True := trivial' \
    Tests.lean 'example : True := trivial' &

# Files in the module system store proofs apart from their public statements.
run_case module-clean accept "standard axioms only" \
    Fixture.lean $'module\npublic import Fixture.Base\npublic theorem t : 1 = 1 := base' \
    Fixture/Base.lean $'module\ntheorem hidden (p : Prop) : p ∨ ¬p := Classical.em p\npublic theorem base : 1 = 1 := (hidden True).elim (fun _ => rfl) (fun _ => rfl)' &

run_case module-sorry reject "sorryAx" \
    Fixture.lean $'module\npublic import Fixture.Base\npublic theorem t : 1 = 2 := base' \
    Fixture/Base.lean $'module\ntheorem hidden : 1 = 2 := sorry\npublic theorem base : 1 = 2 := hidden' &

run_case not-built reject "run 'lake build' first" \
    Fixture.lean 'theorem t : True := trivial' &

wait

FAIL=0
PASS=0
for result in "$RESULTS"/*; do
    if [[ -s "$result" ]]; then
        FAIL=$((FAIL + 1))
        echo "✗ $(basename "$result"): $(cat "$result")"
    else
        PASS=$((PASS + 1))
    fi
done

if [[ $FAIL -gt 0 || $PASS -ne 12 ]]; then
    echo "✗ ${FAIL} failed, ${PASS} passed, 12 expected"
    exit 1
fi
echo "✓ All ${PASS} axiom tests passed."
