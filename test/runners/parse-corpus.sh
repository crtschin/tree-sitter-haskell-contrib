#!/usr/bin/env bash
# Parse a grammar's corpus and emit TAP 14.
#
# Usage: parse-corpus.sh <slug>

set -uo pipefail

dir="$(dirname "$0")"
preset="${1:-}"
[[ -n "$preset" && -x "$dir/../files/${preset}-files.sh" ]] || {
    echo "usage: $0 <slug>  (needs test/files/<slug>-files.sh)" >&2
    exit 64
}

repo="$(cd "$dir/../.." && pwd)"
parser="$repo/tree-sitter-$preset/result/parser"
source "$dir/../lib/parse-lib.sh"
mapfile -t files < <("$dir/../files/${preset}-files.sh")

n=${#files[@]}
echo "TAP version 14"
echo "1..$n"
if [[ $n -eq 0 ]]; then
    echo "Bail out! no files matched for preset $preset"
    exit 1
fi

declare -A error_for=()
if ! collect_parse_errors error_for --lib-path "$parser" --lang-name "${preset//-/_}" "${files[@]}"; then
    echo "Bail out! tree-sitter could not parse preset $preset (build the grammar first?)"
    exit 1
fi

# Strip a known corpus root prefix for human-readable TAP labels.
label_for() {
    local f="$1" root
    for root in "${CABAL_SRC:-}" "${HLS_SRC:-}" "${GHC_SRC:-}"; do
        if [[ -n "$root" && "$f" == "$root"/* ]]; then
            printf '%s' "${f#"$root"/}"
            return
        fi
    done
    printf '%s' "$f"
}

exit_code=0
i=0
for f in "${files[@]}"; do
    i=$((i+1))
    label="$(label_for "$f")"
    if [[ -n "${error_for[$f]:-}" ]]; then
        echo "not ok $i - $label"
        echo "  ---"
        echo "  error: ${error_for[$f]}"
        echo "  ..."
        exit_code=1
    else
        echo "ok $i - $label"
    fi
done

exit $exit_code
