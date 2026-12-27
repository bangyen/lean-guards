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

# Print every tracked Lean file as `path:line:text` with comments removed, so a
# guard can judge the code without tripping over prose. Lines keep their
# indentation, and a line that is all comment is dropped.
lean_code() {
    local file files=()
    while IFS= read -r -d '' file; do
        [[ -f "$file" ]] && files+=("$file")
    done < <(git ls-files -z '*.lean')
    [[ ${#files[@]} -eq 0 ]] && return 0

    printf '%s\0' "${files[@]}" | xargs -0 awk '
        # depth: nesting of /- -/ comments. closer: what ends the open string,
        # or "" outside one. raw: whether that string ignores backslashes.
        FNR == 1 { depth = 0; closer = "" }
        {
            rest = $0
            code = ""
            while (rest != "") {
                if (depth > 0) {
                    if (!match(rest, /\/-|-\//)) break
                    depth += (substr(rest, RSTART, 2) == "/-") ? 1 : -1
                    rest = substr(rest, RSTART + 2)
                    if (depth == 0) code = code " "
                } else if (closer != "") {
                    if (raw) {
                        at = index(rest, closer)
                        size = length(closer)
                        ends = 1
                    } else {
                        at = match(rest, /\\.|"/)
                        size = RLENGTH
                        ends = (substr(rest, at, 1) == "\"")
                    }
                    if (at == 0) { code = code rest; break }
                    code = code substr(rest, 1, at + size - 1)
                    rest = substr(rest, at + size)
                    if (ends) closer = ""
                } else {
                    # The \047 alternative is a quote character literal, which
                    # does not open a string.
                    if (!match(rest, /--|\/-|\047\\?"\047|r#*"|"/)) { code = code rest; break }
                    token = substr(rest, RSTART, RLENGTH)
                    code = code substr(rest, 1, RSTART - 1)
                    rest = substr(rest, RSTART + RLENGTH)
                    if (token == "--") break
                    if (token == "/-") { depth = 1; continue }
                    if (token ~ /^r/) {
                        # An r that ends an identifier is not a raw prefix.
                        raw = (code !~ /[A-Za-z0-9_]$/)
                        closer = raw ? "\"" substr(token, 2, length(token) - 2) : "\""
                    } else if (token == "\"") {
                        raw = 0
                        closer = "\""
                    }
                    code = code token
                }
            }
            if (code ~ /[^[:space:]]/) print FILENAME ":" FNR ":" code
        }
    '
}

# Filter `lean_code` output on stdin to the lines whose code matches a regex.
# The `path:line:` prefix is ignored, so a directory name cannot match.
match_code() {
    PATTERN="$1" awk '
        {
            code = $0
            sub(/^[^:]*:[0-9]+:/, "", code)
            if (code ~ ENVIRON["PATTERN"]) print
        }
    '
}

# Set SEARCH_ROOTS to the library directories, or exit if there are none.
# Roots default to the `lean_lib` names declared in lakefile.toml, so a repo
# only needs to override LEAN_SEARCH_ROOTS when it wants a narrower set.
load_search_roots() {
    if [[ -n "${LEAN_SEARCH_ROOTS:-}" ]]; then
        read -r -a SEARCH_ROOTS <<< "$LEAN_SEARCH_ROOTS"
    else
        read -r -a SEARCH_ROOTS <<< "$(
            awk -F'"' '/^[[:space:]]*name[[:space:]]*=/ && lib { print $2; lib = 0 }
                       /^\[\[lean_lib\]\]/ { lib = 1 }' lakefile.toml | tr '\n' ' '
        )"
    fi

    if [[ ${#SEARCH_ROOTS[@]} -eq 0 ]]; then
        echo "ERROR: No search roots found. Set LEAN_SEARCH_ROOTS or declare [[lean_lib]] entries in lakefile.toml."
        exit 1
    fi
}
