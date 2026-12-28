#!/bin/bash

# Test check_warnings.sh on small projects with a dependency. Separate from
# run_tests.sh because these cases need a Lean toolchain. Set LEAN_TOOLCHAIN to
# choose one, such as leanprover/lean4:v4.28.0.

set -uo pipefail

GUARDS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESULTS="$(mktemp -d)"
trap 'rm -rf "$RESULTS"' EXIT

CLEAN='theorem NAME : True := trivial'
WARNS='theorem NAME (unused : Nat) : True := trivial'
BROKEN='theorem NAME : 1 = 2 := rfl'

# run_case <name> <accept|reject> <needle> <where the dependency lives> <its body> <the project's body>
# Writes a failure message to $RESULTS/<name>, or an empty file on success.
run_case() {
    local name="$1" outcome="$2" needle="$3" dep="$4" dep_body="$5" body="$6"
    local dir out code=0 message=""
    dir="$(mktemp -d)"
    mkdir -p "$dir/$dep/Dep" "$dir/Fixture"
    printf 'name = "fixture"\ndefaultTargets = ["Fixture"]\n\n[[require]]\nname = "dep"\npath = "%s"\n\n[[lean_lib]]\nname = "Fixture"\n' "$dep" > "$dir/lakefile.toml"
    printf 'name = "dep"\n\n[[lean_lib]]\nname = "Dep"\n' > "$dir/$dep/lakefile.toml"
    if [[ -n "${LEAN_TOOLCHAIN:-}" ]]; then
        printf '%s\n' "$LEAN_TOOLCHAIN" | tee "$dir/lean-toolchain" > "$dir/$dep/lean-toolchain"
    fi
    printf 'import Dep.Basic\n' > "$dir/$dep/Dep.lean"
    printf '%s\n' "${dep_body/NAME/dep}" > "$dir/$dep/Dep/Basic.lean"
    printf 'import Fixture.Basic\n' > "$dir/Fixture.lean"
    printf 'import Dep\n%s\n' "${body/NAME/own}" > "$dir/Fixture/Basic.lean"
    out="$(cd "$dir" && "$GUARDS_DIR/check_warnings.sh" 2>&1)" || code=$?
    if [[ "$outcome" == accept && $code -ne 0 ]]; then
        message="expected a pass, but it was rejected:"$'\n'"$out"
    elif [[ "$outcome" == reject && $code -eq 0 ]]; then
        message="expected a rejection, but it passed:"$'\n'"$out"
    elif ! grep -qF -- "$needle" <<< "$out"; then
        message="wanted \"$needle\" in the output:"$'\n'"$out"
    fi
    rm -rf "$dir"
    printf '%s' "$message" > "$RESULTS/$name"
}

PACKAGES=.lake/packages/dep

# The cases are independent and mostly wait on Lean, so run them together.
run_case clean accept "The build has no warnings." "$PACKAGES" "$CLEAN" "$CLEAN" &
run_case dependency accept "ignored 1 modules" "$PACKAGES" "$WARNS" "$CLEAN" &
run_case own reject "  Fixture.Basic" "$PACKAGES" "$CLEAN" "$WARNS" &
# A warning in a dependency must not hide one in the project.
run_case both reject "  Fixture.Basic" "$PACKAGES" "$WARNS" "$WARNS" &
run_case sorry reject "  Fixture.Basic" "$PACKAGES" "$CLEAN" 'theorem NAME : 1 = 2 := sorry' &
run_case broken reject "Build failed." "$PACKAGES" "$CLEAN" "$BROKEN" &
# Only .lake/packages is forgiven: a package kept in the repository is its own.
run_case vendored reject "  Dep.Basic" "vendor/dep" "$WARNS" "$CLEAN" &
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

if [[ $FAIL -gt 0 || $PASS -ne 7 ]]; then
    echo "✗ ${FAIL} failed, ${PASS} passed, 7 expected"
    exit 1
fi
echo "✓ All ${PASS} warning tests passed."
