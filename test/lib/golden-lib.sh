#!/usr/bin/env bash
# Golden format: `## <relpath>` headers, each followed by that sample's lines.

# golden_block <golden> <relpath> -> that sample's lines
golden_block() {
    awk -v h="## $2" '
        $0 == h { on = 1; next }
        /^## / { on = 0 }
        on { print }
    ' "$1"
}

# orphan_blocks <golden> <relpath>... -> headers with no sample
orphan_blocks() {
    local golden="$1"
    shift
    LC_ALL=C comm -23 \
        <(sed -n 's/^## //p' "$golden" | LC_ALL=C sort) \
        <(printf '%s\n' "$@" | LC_ALL=C sort)
}
