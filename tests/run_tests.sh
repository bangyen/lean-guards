#!/bin/bash

# Assert that each guard both rejects code it should reject and accepts code it
# should accept. Running the guards against clean repositories only proves the
# absence of false positives; these cases cover the other direction.
#
# Each case runs in a throwaway git repository, because every guard discovers
# files through `git grep` or `git ls-files` and would otherwise scan this one.

set -uo pipefail

# Without this, a call to a helper that does not exist yet (say, defined further
# down the file) prints "command not found" and the suite still reports success.
trap 'echo "FATAL: unexpected error on line $LINENO"; exit 1' ERR

GUARDS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0
FAILURES=()

# Per-case environment for the guard under test, as NAME=VALUE entries. Set it
# immediately before a case; both helpers clear it afterwards so it cannot leak.
GUARD_ENV=()

CANONICAL_HEADER="/-
Copyright (c) 2026 Bangyen Pham. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Bangyen Pham
-/"

# Build a git repository holding a single Lean file, plus the lakefile that
# check_import.sh reads to discover its search roots.
make_repo() {
    local dir="$1" path="$2" body="$3"
    mkdir -p "$dir/$(dirname "$path")"
    printf '%s\n' "$body" > "$dir/$path"
    cat > "$dir/lakefile.toml" <<'LAKE'
name = "fixture"

[[lean_lib]]
name = "Fixture"
LAKE
    git -C "$dir" init -q
    git -C "$dir" add -A
    git -C "$dir" -c user.email=t@t -c user.name=t commit -q -m fixture
}

# Like make_repo, but takes alternating path/body pairs for the guards that
# reason about a file tree rather than a single file.
make_repo_multi() {
    local dir="$1"; shift
    while [[ $# -gt 0 ]]; do
        mkdir -p "$dir/$(dirname "$1")"
        printf '%s\n' "$2" > "$dir/$1"
        shift 2
    done
    cat > "$dir/lakefile.toml" <<'LAKE'
name = "fixture"

[[lean_lib]]
name = "Fixture"
LAKE
    git -C "$dir" init -q
    git -C "$dir" add -A
    git -C "$dir" -c user.email=t@t -c user.name=t commit -q -m fixture
}

# expect_reject_multi <name> <guard> <needle> <path> <body> [<path> <body>...]
expect_reject_multi() {
    local name="$1" guard="$2" needle="$3"; shift 3
    local dir out code guard_argv
    dir="$(mktemp -d)"
    make_repo_multi "$dir" "$@"
    read -r -a guard_argv <<< "$guard"
    guard_argv[0]="$GUARDS_DIR/${guard_argv[0]}"
    out="$(cd "$dir" && env ${GUARD_ENV[@]+"${GUARD_ENV[@]}"} "${guard_argv[@]}" 2>&1)"
    code=$?
    rm -rf "$dir"

    if [[ $code -eq 0 ]]; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: expected $guard to reject, but it passed")
    elif ! grep -qF "$needle" <<< "$out"; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: $guard rejected, but not for the expected reason (wanted \"$needle\")")
    else
        PASS=$((PASS + 1))
    fi
    GUARD_ENV=()
}

# expect_accept_multi <name> <guard> <path> <body> [<path> <body>...]
expect_accept_multi() {
    local name="$1" guard="$2"; shift 2
    local dir out code guard_argv
    dir="$(mktemp -d)"
    make_repo_multi "$dir" "$@"
    read -r -a guard_argv <<< "$guard"
    guard_argv[0]="$GUARDS_DIR/${guard_argv[0]}"
    out="$(cd "$dir" && env ${GUARD_ENV[@]+"${GUARD_ENV[@]}"} "${guard_argv[@]}" 2>&1)"
    code=$?
    rm -rf "$dir"

    if [[ $code -ne 0 ]]; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: expected $guard to accept, but it rejected:"$'\n'"$out")
    else
        PASS=$((PASS + 1))
    fi
    GUARD_ENV=()
}

# expect_reject <name> <guard> <expected-output-substring> <lean-path> <body>
# The substring assertion matters: a guard that fails for an unrelated reason
# (missing file, syntax error) still exits non-zero and would pass without it.
expect_reject() {
    local name="$1" guard="$2" needle="$3" path="$4" body="$5"
    local dir out code guard_argv
    dir="$(mktemp -d)"
    make_repo "$dir" "$path" "$body"
    read -r -a guard_argv <<< "$guard"
    guard_argv[0]="$GUARDS_DIR/${guard_argv[0]}"
    out="$(cd "$dir" && env ${GUARD_ENV[@]+"${GUARD_ENV[@]}"} "${guard_argv[@]}" 2>&1)"
    code=$?
    rm -rf "$dir"

    if [[ $code -eq 0 ]]; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: expected $guard to reject, but it passed")
    elif ! grep -qF "$needle" <<< "$out"; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: $guard rejected, but not for the expected reason (wanted \"$needle\")")
    else
        PASS=$((PASS + 1))
    fi
    GUARD_ENV=()
}

# expect_accept <name> <guard> <lean-path> <body>
expect_accept() {
    local name="$1" guard="$2" path="$3" body="$4"
    local dir out code guard_argv
    dir="$(mktemp -d)"
    make_repo "$dir" "$path" "$body"
    read -r -a guard_argv <<< "$guard"
    guard_argv[0]="$GUARDS_DIR/${guard_argv[0]}"
    out="$(cd "$dir" && env ${GUARD_ENV[@]+"${GUARD_ENV[@]}"} "${guard_argv[@]}" 2>&1)"
    code=$?
    rm -rf "$dir"

    if [[ $code -ne 0 ]]; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: expected $guard to accept, but it rejected:"$'\n'"$out")
    else
        PASS=$((PASS + 1))
    fi
    GUARD_ENV=()
}

# check_config validates .guards.env rather than Lean sources, so it gets a
# repository holding that file instead of a fixture module.
expect_config() {
    local name="$1" outcome="$2" needle="$3" body="$4"
    local dir out code
    dir="$(mktemp -d)"
    printf '%s\n' "$body" > "$dir/.guards.env"
    out="$(cd "$dir" && "$GUARDS_DIR/check_config.sh" 2>&1)"
    code=$?
    rm -rf "$dir"

    if [[ "$outcome" == reject && $code -eq 0 ]]; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: expected check_config.sh to reject, but it passed")
    elif [[ "$outcome" == reject ]] && ! grep -qF "$needle" <<< "$out"; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: check_config.sh rejected, but not for the expected reason (wanted \"$needle\")")
    elif [[ "$outcome" == accept && $code -ne 0 ]]; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: expected check_config.sh to accept, but it rejected:"$'\n'"$out")
    else
        PASS=$((PASS + 1))
    fi
}

# Like expect_config, but also writes a LICENSE file, so the cross-checks
# between .guards.env and LICENSE have something to compare against.
expect_config_licensed() {
    local name="$1" outcome="$2" needle="$3" license_body="$4" body="$5"
    local dir out code
    dir="$(mktemp -d)"
    printf '%s\n' "$license_body" > "$dir/LICENSE"
    printf '%s\n' "$body" > "$dir/.guards.env"
    out="$(cd "$dir" && "$GUARDS_DIR/check_config.sh" 2>&1)"
    code=$?
    rm -rf "$dir"

    if [[ "$outcome" == reject && $code -eq 0 ]]; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: expected check_config.sh to reject, but it passed")
    elif [[ "$outcome" == reject ]] && ! grep -qF "$needle" <<< "$out"; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: check_config.sh rejected, but not for the expected reason (wanted \"$needle\")")
    elif [[ "$outcome" == accept && $code -ne 0 ]]; then
        FAIL=$((FAIL + 1)); FAILURES+=("$name: expected check_config.sh to accept, but it rejected:"$'\n'"$out")
    else
        PASS=$((PASS + 1))
    fi
}

# --- check_banned -----------------------------------------------------------

expect_reject "banned/sorry" check_banned.sh "banned pattern" Fixture/A.lean \
'theorem t : True := by sorry'

expect_accept "banned/clean" check_banned.sh Fixture/A.lean \
'theorem t : True := by trivial'

# --- check_simp -------------------------------------------------------------

expect_reject "simp/unsqueezed" check_simp.sh "unsqueezed" Fixture/A.lean \
'theorem t : True := by simp'

expect_accept "simp/squeezed" check_simp.sh Fixture/A.lean \
'theorem t : True := by simp only [] <;> trivial'

# --- check_naming -----------------------------------------------------------

expect_reject "naming/snake_case def" check_naming.sh "camelCase" Fixture/A.lean \
'def foo_bar : Nat := 0'

expect_accept "naming/camelCase def" check_naming.sh Fixture/A.lean \
'def fooBar : Nat := 0'

# --- check_long_file --------------------------------------------------------

LONG_BODY="$(for i in $(seq 1 40); do echo "-- filler line $i"; done)"

# Drive the thresholds down rather than committing a fixture hundreds of lines
# long. The same fixture passing under a high cap and failing under a low one
# also shows the thresholds are honoured, not merely accepted.
GUARD_ENV=(MAX_LEAN_FILE_LINES=20 SOFT_LEAN_FILE_MAX_LINES=15 SOFT_LEAN_FILE_MIN_LINES=1)
expect_reject "long_file/over hard limit" check_long_file.sh "longer than hard limit" Fixture/A.lean \
"$LONG_BODY"

GUARD_ENV=(MAX_LEAN_FILE_LINES=100 SOFT_LEAN_FILE_MAX_LINES=90 SOFT_LEAN_FILE_MIN_LINES=1)
expect_accept "long_file/under hard limit" check_long_file.sh Fixture/A.lean \
"$LONG_BODY"

# --- check_description ------------------------------------------------------

expect_reject "description/missing module doc" check_description.sh "missing module doc" Fixture/A.lean \
'theorem foo_bar : True := trivial'

expect_reject "description/theorem not listed" check_description.sh "is not listed in the Theorems section" Fixture/A.lean \
'/-!
# Fixture

## Theorems

- `something_else`
-/

theorem foo_bar : True := trivial'

expect_accept "description/theorem listed" check_description.sh Fixture/A.lean \
'/-!
# Fixture

## Theorems

- `foo_bar`
-/

theorem foo_bar : True := trivial'

# A prime in the declaration name. The pre-fix regex stopped at the apostrophe,
# read the documented name as `foo` and the declaration as `foo'`, and reported
# a mismatch on a correctly documented file.
expect_accept "description/prime identifier documented" check_description.sh Fixture/A.lean \
"/-!
# Fixture

## Theorems

- \`foo_bar'\`
-/

theorem foo_bar' : True := trivial"

# --- check_copyright --------------------------------------------------------

expect_reject "copyright/missing header" check_copyright.sh "copyright header" Fixture/A.lean \
'theorem t : True := trivial'

expect_accept "copyright/canonical header" check_copyright.sh Fixture/A.lean \
"$CANONICAL_HEADER

theorem t : True := trivial"

# A near-miss: right shape, wrong text. The header is compared exactly, so this
# must still be rejected.
expect_reject "copyright/altered header" check_copyright.sh "copyright header" Fixture/A.lean \
'/-
Copyright (c) 2026 Someone Else. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Someone Else
-/

theorem t : True := trivial'

# --- check_proof_length -----------------------------------------------------

# Advisory by default; only a hard cap fails. Both cases set one so the check
# has a definite outcome rather than warning either way.
LONG_PROOF="theorem t : True := by
$(for i in $(seq 1 12); do echo "  -- step $i"; done)
  trivial"

GUARD_ENV=(HARD_PROOF_MAX_LINES=5 SOFT_PROOF_MIN_LINES=1 SOFT_PROOF_MAX_LINES=4)
expect_reject "proof_length/over hard cap" check_proof_length.sh "hard limit" Fixture/A.lean \
"$LONG_PROOF"

GUARD_ENV=(HARD_PROOF_MAX_LINES=50 SOFT_PROOF_MIN_LINES=1 SOFT_PROOF_MAX_LINES=40)
expect_accept "proof_length/under hard cap" check_proof_length.sh Fixture/A.lean \
"$LONG_PROOF"

# --- format_lean ------------------------------------------------------------

expect_reject "format/trailing whitespace" "format_lean.sh --check" "require formatting" Fixture/A.lean \
'theorem t : True := trivial   '

expect_reject "format/unsorted imports" "format_lean.sh --check" "require formatting" Fixture/A.lean \
'import Fixture.Zebra
import Fixture.Alpha

theorem t : True := trivial'

expect_accept "format/clean" "format_lean.sh --check" Fixture/A.lean \
'import Fixture.Alpha
import Fixture.Zebra

theorem t : True := trivial'

# --- check_import -----------------------------------------------------------

# Fixture/Sub.lean is the aggregator for Fixture/Sub/; omitting the child import
# is the violation.
expect_reject_multi "import/aggregator missing child" check_import.sh "missing 'import Fixture.Sub.Leaf'" \
    Fixture.lean 'import Fixture.Sub' \
    Fixture/Sub.lean '-- aggregator with no child import' \
    Fixture/Sub/Leaf.lean 'theorem t : True := trivial'

expect_accept_multi "import/aggregator complete" check_import.sh \
    Fixture.lean 'import Fixture.Sub' \
    Fixture/Sub.lean 'import Fixture.Sub.Leaf' \
    Fixture/Sub/Leaf.lean 'theorem t : True := trivial'

expect_reject_multi "import/aggregator absent" check_import.sh "Missing aggregator file" \
    Fixture.lean 'import Fixture.Sub.Leaf' \
    Fixture/Sub/Leaf.lean 'theorem t : True := trivial'

# Files that use the module system can write `public import`, `meta import` and
# `import all`. All of them count.
expect_accept_multi "import/module system imports" check_import.sh \
    Fixture.lean $'module\n\npublic import Fixture.A\nmeta import Fixture.B\npublic meta import Fixture.C\nimport all Fixture.D' \
    Fixture/A.lean 'theorem a : True := trivial' \
    Fixture/B.lean 'theorem b : True := trivial' \
    Fixture/C.lean 'theorem c : True := trivial' \
    Fixture/D.lean 'theorem d : True := trivial'

expect_reject_multi "import/public import of another module" check_import.sh "missing 'import Fixture.B'" \
    Fixture.lean $'module\n\npublic import Fixture.A' \
    Fixture/A.lean 'theorem a : True := trivial' \
    Fixture/B.lean 'theorem b : True := trivial'

# --- check_banned word boundaries -------------------------------------------

# Bare substrings fired on ordinary names containing a banned word. These pin
# the boundary behaviour so the false positives cannot return.
expect_accept "banned/partialOrder is not partial" check_banned.sh Fixture/A.lean \
'def partialOrderThing : Nat := 0'

expect_accept "banned/axiomatic is not axiom" check_banned.sh Fixture/A.lean \
'def axiomaticFoo : Nat := 0'

expect_reject "banned/real partial still caught" check_banned.sh "banned pattern: partial" Fixture/A.lean \
'partial def loop : Nat -> Nat := fun n => loop n'

expect_reject "banned/native_decide" check_banned.sh "native_decide" Fixture/A.lean \
'theorem t : True := by native_decide'

expect_reject "banned/extern" check_banned.sh "extern" Fixture/A.lean \
'@[extern "c_impl"] def f : Nat := 0'

# --- check_config -----------------------------------------------------------

expect_config "config/valid" accept "" \
'MAX_LEAN_FILE_LINES=700
SOFT_LEAN_FILE_MAX_LINES=400'

# The bug this guard exists for: a misspelled name is ignored when sourced, so
# the repository silently runs on the default limit.
expect_config "config/unknown setting" reject "unknown setting" \
'MAX_LEAN_FILE_LINE=700'

expect_config "config/non-integer" reject "must be a non-negative integer" \
'MAX_LEAN_FILE_LINES=lots'

expect_config "config/soft above hard" reject "must be below MAX_LEAN_FILE_LINES" \
'MAX_LEAN_FILE_LINES=100
SOFT_LEAN_FILE_MAX_LINES=200'

expect_config "config/malformed line" reject "not a NAME=VALUE" \
'this is not an assignment'


# --- check_copyright parameterization ---------------------------------------

OTHER_HEADER='/-
Copyright (c) 2030 Ada Lovelace. All rights reserved.
Released under MIT license as described in the file LICENSE.
Authors: Ada Lovelace
-/

theorem t : True := trivial'

# The holder and year were hardcoded, so the guard only ever worked for one
# repository. Under a matching config another project's header is canonical.
GUARD_ENV=(COPYRIGHT_HOLDER="Ada Lovelace" COPYRIGHT_YEAR=2030 COPYRIGHT_LICENSE=MIT)
expect_accept "copyright/other holder configured" check_copyright.sh Fixture/A.lean \
"$OTHER_HEADER"

# The same file must still fail under the defaults.
expect_reject "copyright/other holder unconfigured" check_copyright.sh "copyright header" Fixture/A.lean \
"$OTHER_HEADER"

GUARD_ENV=(COPYRIGHT_YEAR=99)
expect_reject "copyright/bad year value" check_copyright.sh "four-digit year" Fixture/A.lean \
"$CANONICAL_HEADER

theorem t : True := trivial"

# --- check_config: non-integer settings --------------------------------------

expect_config "config/copyright settings valid" accept "" \
'COPYRIGHT_HOLDER="Ada Lovelace"
COPYRIGHT_YEAR=2030'

expect_config "config/bad copyright year" reject "four-digit year" \
'COPYRIGHT_YEAR=20'

expect_config "config/empty holder" reject "must not be empty" \
'COPYRIGHT_HOLDER='

# A root that does not exist makes every guard scan nothing and pass, which is
# indistinguishable from a clean repository.
expect_config "config/nonexistent search root" reject "not a directory" \
'LEAN_SEARCH_ROOTS=NoSuchDir'

# --- check_config: agreement with LICENSE ------------------------------------

MIT_LICENSE='MIT License

Copyright (c) 2026 Bangyen Pham'

APACHE_LICENSE='                                 Apache License
                           Version 2.0, January 2004

   Copyright 2026 Bangyen Pham'

# The drift this catches: two repositories carried Apache headers under an MIT
# LICENSE, and nothing noticed because the guard hardcoded the license.
expect_config_licensed "config/license disagrees with LICENSE" reject "does not look like a" \
"$MIT_LICENSE" 'COPYRIGHT_LICENSE="Apache 2.0"'

expect_config_licensed "config/license agrees with LICENSE" accept "" \
"$MIT_LICENSE" 'COPYRIGHT_LICENSE=MIT'

expect_config_licensed "config/apache agrees with LICENSE" accept "" \
"$APACHE_LICENSE" 'COPYRIGHT_LICENSE="Apache 2.0"'

expect_config_licensed "config/holder absent from LICENSE" reject "does not appear in LICENSE" \
"$MIT_LICENSE" 'COPYRIGHT_LICENSE=MIT
COPYRIGHT_HOLDER="Ada Lovelace"'

# An unquoted two-word value makes `source` run the second word as a command and
# leaves the variable empty, so the guard silently falls back to its default.
expect_config "config/unquoted value with spaces" reject "must be quoted" \
'COPYRIGHT_HOLDER=Ada Lovelace'

# --- check_banned: aliases of banned constructs ------------------------------

expect_reject "banned/decide +native" check_banned.sh "native" Fixture/A.lean \
'theorem t : 1 = 1 := by decide +native'

expect_reject "banned/decide +kernel +native" check_banned.sh "native" Fixture/A.lean \
'theorem t : 1 = 1 := by decide +kernel +native'

expect_reject "banned/native config" check_banned.sh "native" Fixture/A.lean \
'theorem t : 1 = 1 := by decide (config := { native := true })'

expect_accept "banned/decide +kernel" check_banned.sh Fixture/A.lean \
'theorem t : 1 = 1 := by decide +kernel'

expect_reject "banned/sorryAx" check_banned.sh "banned pattern: sorryAx" Fixture/A.lean \
'theorem t : False := sorryAx _'

# --- outside a git repository ------------------------------------------------

# Guards find files through git, so a git failure looks like "no matches" and
# used to pass. The fixture is clean: only the missing repository can fail it.
expect_reject_without_git() {
    local guard="$1" dir out code guard_argv
    dir="$(mktemp -d)"
    printf '[[lean_lib]]\nname = "Fixture"\n' > "$dir/lakefile.toml"
    read -r -a guard_argv <<< "$guard"
    guard_argv[0]="$GUARDS_DIR/${guard_argv[0]}"
    out="$(cd "$dir" && GIT_CEILING_DIRECTORIES="$dir" "${guard_argv[@]}" 2>&1)"
    code=$?
    rm -rf "$dir"

    if [[ $code -eq 0 ]]; then
        FAIL=$((FAIL + 1)); FAILURES+=("no git/$guard: expected a failure, but it passed")
    elif ! grep -qF "not inside a git work tree" <<< "$out"; then
        FAIL=$((FAIL + 1)); FAILURES+=("no git/$guard: failed, but not for the expected reason:"$'\n'"$out")
    else
        PASS=$((PASS + 1))
    fi
}

for guard in check_banned.sh check_import.sh check_simp.sh check_copyright.sh \
    check_description.sh check_long_file.sh check_proof_length.sh \
    check_naming.sh "format_lean.sh --check"; do
    expect_reject_without_git "$guard"
done

# --- check_simp: each occurrence is judged on its own ------------------------

expect_reject "simp/bare simp beside simp only" check_simp.sh "unsqueezed" Fixture/A.lean \
'theorem t : True := by simp; simp only [foo]'

expect_reject "simp/only in a comment" check_simp.sh "unsqueezed" Fixture/A.lean \
'theorem t : True := by simp -- only'

expect_reject "simp/bare simp beside attribute" check_simp.sh "unsqueezed" Fixture/A.lean \
'@[simp] theorem t : True := by simp'

expect_accept "simp/simp? with lemmas" check_simp.sh Fixture/A.lean \
'theorem t : True := by simp? [foo]'

expect_accept "simp/options before only" check_simp.sh Fixture/A.lean \
'theorem t : True := by
  simp (config := { decide := true }) only [foo]
  simp +arith only [foo]
  simp (disch := (first | a | b)) only [foo];simpa! only [foo] using bar
  dsimp only'

expect_accept "simp/attributes" check_simp.sh Fixture/A.lean \
'@[simp] theorem t : True := trivial
attribute [-simp] t'

# --- check_naming: modifiers and other declaration kinds ---------------------

for decl in 'private def foo_bar : Nat := 0' '@[simp] def foo_bar : Nat := 0' \
    '@[simp] private noncomputable def foo_bar : Nat := 0' \
    'abbrev foo_bar := Nat' 'inductive Foo_bar' 'def Foo.bar_baz : Nat := 0'; do
    expect_reject "naming/$decl" check_naming.sh "camelCase" Fixture/A.lean "$decl"
done

expect_accept "naming/theorems stay snake_case" check_naming.sh Fixture/A.lean \
'@[simp] theorem foo_bar : True := trivial
private def Foo.barBaz (some_arg : Nat) : Nat := some_arg'

# --- check_proof_length: where a proof starts and stops ----------------------

for prefix in 'private ' '@[simp] ' '@[simp] private '; do
    GUARD_ENV=(HARD_PROOF_MAX_LINES=5 SOFT_PROOF_MIN_LINES=1 SOFT_PROOF_MAX_LINES=4)
    expect_reject "proof_length/${prefix}theorem" check_proof_length.sh ":t:14" Fixture/A.lean \
"${prefix}${LONG_PROOF}"
done

# The declarations after a theorem are not part of its proof.
for next in 'def x := 0' 'private def x := 0' '@[simp]' '/-- doc -/' 'end Foo'; do
    GUARD_ENV=(HARD_PROOF_MAX_LINES=5 SOFT_PROOF_MIN_LINES=1 SOFT_PROOF_MAX_LINES=4)
    expect_accept "proof_length/stops at $next" check_proof_length.sh Fixture/A.lean \
"theorem t : True := trivial

$next
$LONG_BODY"
done

# An indented `open ... in` is a tactic, not the next declaration.
GUARD_ENV=(HARD_PROOF_MAX_LINES=5 SOFT_PROOF_MIN_LINES=1 SOFT_PROOF_MAX_LINES=4)
expect_reject "proof_length/indented open stays in proof" check_proof_length.sh ":t:15" Fixture/A.lean \
"${LONG_PROOF/  -- step 1/  open Classical in
  -- step 1}"

# --- check_description: attributed theorems ----------------------------------

expect_reject "description/only attributed theorems" check_description.sh "missing Theorems section" Fixture/A.lean \
'/-!
# Fixture
-/

@[simp] theorem foo_bar : True := trivial'

expect_reject "description/several modifiers" check_description.sh "'foo_bar' is not listed" Fixture/A.lean \
'/-!
# Fixture
-/

@[simp] protected theorem foo_bar : True := trivial'

expect_accept "description/private theorems need no listing" check_description.sh Fixture/A.lean \
'/-!
# Fixture
-/

@[simp] private theorem foo_bar : True := trivial'

# --- check_all ---------------------------------------------------------------

# Sourcing an invalid config first died with "command not found" before
# check_config could explain the problem.
expect_reject_multi "all/invalid config is explained" check_all.sh "must be quoted" \
    .guards.env 'COPYRIGHT_HOLDER=Ada Lovelace' \
    Fixture.lean "$CANONICAL_HEADER"

ALL_CLEAN="$CANONICAL_HEADER

/-!
# Fixture
-/"

expect_accept_multi "all/clean repository" check_all.sh \
    Fixture.lean "$ALL_CLEAN"

# The settings must still reach the guards that run after the config check.
expect_reject_multi "all/settings reach the guards" check_all.sh "hard limit 5 lines" \
    .guards.env $'MAX_LEAN_FILE_LINES=5\nSOFT_LEAN_FILE_MAX_LINES=4\nSOFT_LEAN_FILE_MIN_LINES=1' \
    Fixture.lean "$ALL_CLEAN"

# --- comments are not code ---------------------------------------------------

expect_accept "comments/banned words" check_banned.sh Fixture/A.lean \
'-- a partial order on terms
/- no axiom here
   /- nested -/ still a comment: sorry
-/
/-- An unsafe-looking doc comment. -/
theorem t : True := trivial -- no sorry needed'

expect_accept "comments/simp" check_simp.sh Fixture/A.lean \
'-- we use simp here
theorem t : True := trivial /- simp would work -/'

expect_accept "comments/naming" check_naming.sh Fixture/A.lean \
'/- An example:
def foo_bar := 0
-/'

# Stripping comments must not hide the code around them.
expect_reject "comments/code after a block comment" check_banned.sh "A.lean:2:" Fixture/A.lean \
'/- a /- nested -/ comment
-/ theorem t : False := sorry'

expect_reject "comments/code before a line comment" check_banned.sh "banned pattern: sorry" Fixture/A.lean \
'theorem t : False := sorry -- later'

# Comment markers inside strings and character literals open nothing.
expect_reject "comments/marker in string" check_banned.sh "banned pattern: sorry" Fixture/A.lean \
'def a := "/- \" /-"; theorem t : False := sorry'

expect_reject "comments/marker in raw string" check_banned.sh "banned pattern: sorry" Fixture/A.lean \
'def a := r"\"; def b := r#"" /- "#; theorem t : False := sorry'

expect_reject "comments/quote character" check_banned.sh "banned pattern: sorry" Fixture/A.lean \
"def q := '\"'; def r := '\\\"'
/- \" -/ theorem t : False := sorry"

# These markers live in comments, so comments still count for them.
expect_reject "comments/nolint marker" check_banned.sh "banned pattern: nolint" Fixture/A.lean \
'theorem t : True := trivial -- nolint'

expect_accept "comments/no_squeeze marker" check_simp.sh Fixture/A.lean \
'theorem t : True := by simp -- no_squeeze'

expect_reject "comments/no_squeeze covers one line" check_simp.sh "A.lean:2:" Fixture/A.lean \
'theorem t : True := by simp -- no_squeeze
theorem u : True := by simp'

# --- check_config: LICENSE without a .guards.env -----------------------------

expect_reject_multi "config/defaults disagree with LICENSE" check_config.sh "does not look like a" \
    LICENSE "$MIT_LICENSE" Fixture.lean ''

expect_accept_multi "config/defaults agree with LICENSE" check_config.sh \
    LICENSE "$APACHE_LICENSE" Fixture.lean ''

# --- check_description: several names on one line ----------------------------

expect_accept "description/names share a line" check_description.sh Fixture/A.lean \
'/-!
# Fixture

## Theorems

- `foo`, `bar` and `baz`: these build on `some_other_lemma`
-/

theorem foo : True := trivial
theorem bar : True := trivial
theorem baz : True := trivial'

expect_reject "description/undeclared name on shared line" check_description.sh "lists 'bar'" Fixture/A.lean \
'/-!
# Fixture

## Theorems

- `foo`, `bar`
-/

theorem foo : True := trivial'

# --- format_lean: module-system imports and file modes -----------------------

expect_reject "format/unsorted public imports" "format_lean.sh --check" "require formatting" Fixture/A.lean \
'module

public import Fixture.Zebra
public import Fixture.Alpha'

expect_accept "format/sorted mixed imports" "format_lean.sh --check" Fixture/A.lean \
'module

import Fixture.Zebra
import all Fixture.Alpha
public import Fixture.Alpha
public meta import Fixture.Alpha'

expect_format_keeps_mode() {
    local dir mode
    dir="$(mktemp -d)"
    printf 'theorem t : True := trivial   \n' > "$dir/A.lean"
    chmod 644 "$dir/A.lean"
    (cd "$dir" && "$GUARDS_DIR/format_lean.sh" A.lean >/dev/null 2>&1)
    mode="$(find "$dir/A.lean" -perm 644)"
    if [[ -z "$mode" ]]; then
        FAIL=$((FAIL + 1)); FAILURES+=("$1: formatting changed the file mode")
    elif [[ "$(cat "$dir/A.lean")" != 'theorem t : True := trivial' ]]; then
        FAIL=$((FAIL + 1)); FAILURES+=("$1: the file was not formatted")
    else
        PASS=$((PASS + 1))
    fi
    rm -rf "$dir"
}
expect_format_keeps_mode "format/keeps file mode"

# --- summary ----------------------------------------------------------------

echo
if [[ $FAIL -gt 0 ]]; then
    echo "✗ ${FAIL} failed, ${PASS} passed"
    printf '  - %s\n' "${FAILURES[@]}"
    exit 1
fi

echo "✓ All ${PASS} guard tests passed."
