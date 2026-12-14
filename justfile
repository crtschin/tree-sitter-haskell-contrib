mod cabal 'tree-sitter-cabal'
mod cabal-project 'tree-sitter-cabal-project'
mod ghc-core 'tree-sitter-ghc-core'
mod ghc-core-explain 'tree-sitter-ghc-core-explain'
mod ghc-stg 'tree-sitter-ghc-stg'
mod ghc-cmm 'tree-sitter-ghc-cmm'
mod ghc-dump 'tree-sitter-ghc-dump'

# Must list every `mod` above.
grammars := "cabal cabal-project ghc-core ghc-core-explain ghc-stg ghc-cmm ghc-dump"
il_grammars := "ghc-core ghc-core-explain ghc-stg ghc-cmm ghc-dump"

default: test

_each list recipe *args:
    #!/usr/bin/env bash
    set -uo pipefail
    rc=0
    for g in {{ list }}; do
        echo "==> $g"
        just "$g::{{ recipe }}" {{ args }} || rc=1
    done
    exit "$rc"

# Run every grammar's full suite to completion (keep going past failures), then
# exit non-zero if any grammar failed. The IL grammars' gen-corpus step validates
# against every flake `ghcVersions` GHC by default (heavy; pulls each closure);
# `--fast` restricts it to the single default GHC (see test/runners/gen-corpus.sh).
#
# Suite selectors (local devShell only; the ci shell lacks valgrind/hyperfine):
#   --allocation   rewrite+drift-check each grammar's test/alloc.golden (dhat)
#   --performance  hyperfine throughput per grammar (relative, nothing committed)
# With either selector the correctness suite is skipped; without one it runs.
test *flags:
    #!/usr/bin/env bash
    set -uo pipefail
    f=" {{ flags }} "
    [[ "$f" == *" --fast "* ]] || export GEN_GHC=all
    rc=0
    for g in {{ grammars }}; do
        echo "==> $g"
        if [[ "$f" == *" --allocation "* || "$f" == *" --performance "* ]]; then
            [[ "$f" == *" --performance "* ]] && { just "$g::bench" || rc=1; }
            [[ "$f" == *" --allocation "* ]] && { just "$g::alloc" || rc=1; }
        else
            just "$g::test" || rc=1
        fi
    done
    exit "$rc"

# Build every grammar
build: (_each grammars "build")

# Static checks for every grammar and the CI matrix
check: (_each grammars "check") check-ci-matrix

# Check the CI GHC matrix matches flake.nix
check-ci-matrix:
    #!/usr/bin/env bash
    set -euo pipefail
    flake="$(nix eval --raw .#ghcVersions --apply 'builtins.concatStringsSep ", "')"
    matrix="$(sed -nE 's/^ *ghc: \[(.*)\]$/\1/p' .github/workflows/test.yml)"
    [[ "$flake" == "$matrix" ]] || {
        echo "cross-ghc matrix [$matrix] differs from flake.nix ghcVersions [$flake]" >&2
        exit 1
    }

# Format every grammar and the flake (mode: write|check)
fmt mode="write": (_each grammars "fmt" mode)
    nixfmt {{ if mode == "check" { "--check" } else { "" } }} flake.nix

# Clean build artifacts in every grammar
clean: (_each grammars "clean")

# Build + parse the GHC dump-flag matrix per IL grammar as a TAP suite. Needs a
# GHC compiler. Ephemeral. Uses the default GHC; set GEN_GHC=all (or a space-
# separated list of nixpkgs haskell.compiler attrs) for the cross-version matrix.
gen-corpus: (_each il_grammars "gen-corpus")

# Run the extraction-golden gate (asserts info shape/extraction, not just no-error) for every grammar. Also run by `test`.
extract: (_each grammars "extract")

# Regenerate every grammar's extraction golden (review the diff before committing).
update-extractions: (_each grammars "update-extractions")

# Generate flamegraphs for the corpus-backed grammars.
flamegraph: cabal::flamegraph cabal-project::flamegraph

# Benchmark the corpus-backed grammars with hyperfine. (Every grammar via
# `just test --performance`.)
bench: cabal::bench cabal-project::bench

# Profile the corpus-backed grammars under valgrind (tool = callgrind |
# cachegrind | memcheck | massif). Emits valgrind-<preset>.{out,txt} at the
# repo root.
valgrind tool="callgrind": (cabal::valgrind tool) (cabal-project::valgrind tool)

# Parse both cabal corpora with scanner instrumentation enabled. Emits one
# [scanner-stats] line per grammar on stderr.
stats: cabal::stats cabal-project::stats

# Update flake inputs.
update +args:
  nix flake update {{args}}
