{
  inputs = {
    nixpkgs.url = "flake:nixpkgs/nixpkgs-unstable";
    utils.url = "github:numtide/flake-utils";
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    cabal-src = {
      url = "github:haskell/cabal";
      flake = false;
    };
    hls-src = {
      url = "github:haskell/haskell-language-server";
      flake = false;
    };
    ghc-src = {
      url = "github:ghc/ghc";
      flake = false;
    };
  };

  outputs =
    {
      nixpkgs,
      utils,
      git-hooks,
      cabal-src,
      hls-src,
      ghc-src,
      ...
    }:
    (utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = import nixpkgs {
          inherit system;
          overlays = [ ];
        };
        inherit (pkgs) lib;

        # Copy from ./. so symlinks into ./common resolve.
        buildTreeSitterPkg =
          pname:
          let
            config = lib.importJSON ./${pname}/tree-sitter.json;
            composedSrc = pkgs.runCommand "${pname}-src" { } ''
              cp -rL ${./.}/${pname} $out
            '';
          in
          pkgs.tree-sitter.buildGrammar {
            language = (lib.head config.grammars).name;
            inherit (config.metadata) version;
            src = composedSrc;
            generate = true;
          };

        grammarPackages = lib.genAttrs (lib.attrNames (
          lib.filterAttrs (name: type: type == "directory" && lib.hasPrefix "tree-sitter-" name) (
            builtins.readDir ./.
          )
        )) buildTreeSitterPkg;

        # git-hooks.nix wires the generated git hooks into .git/hooks on `nix
        # develop` and `nix flake check` runs them. Entries shell out to the
        # justfile, the single source of truth shared with CI (see
        # .github/workflows/test.yml). fmt + static checks are cheap, so they
        # gate every commit. just test (the slow grammar build + corpus parse)
        # is disabled as a push gate and left to CI and manual runs.
        # Hooks assume the devShell is active (direnv `use flake`), so
        # tree-sitter/nixfmt/prettier and `nix` are on PATH for the recipes.
        pre-commit-check = git-hooks.lib.${system}.run {
          src = ./.;
          hooks =
            let
              just = "${pkgs.just}/bin/just";
            in
            {
              just-fmt = {
                enable = true;
                name = "just fmt check";
                entry = "${just} fmt check";
                language = "system";
                pass_filenames = false;
                stages = [ "pre-commit" ];
              };
              just-check = {
                enable = true;
                name = "just check";
                entry = "${just} check";
                language = "system";
                pass_filenames = false;
                stages = [ "pre-commit" ];
              };
              just-test = {
                enable = false;
                name = "just test";
                entry = "${just} test";
                language = "system";
                pass_filenames = false;
                stages = [ "pre-push" ];
              };
            };
        };

        # Tools the CI recipes (just check / test / fmt check) shell out to.
        # Factored out so the minimal `ci` devShell drops the local
        # profiling/editor tooling while sharing one source of truth with default.
        ciPackages = with pkgs; [
          just
          nixfmt
          prettier
          tapview
          tree-sitter
        ];

        # Corpus sources the parse/validate recipes read via env
        # (test/runners/parse-corpus.sh, test/files/*.sh, validate-injections.sh).
        corpusEnv = {
          CABAL_SRC = "${cabal-src}";
          HLS_SRC = "${hls-src}";
          GHC_SRC = "${ghc-src}";
        };
      in
      {
        packages = grammarPackages;

        # `nix flake check` runs the hooks over the tree, failing on a diff or
        # a broken grammar.
        checks.pre-commit-check = pre-commit-check;

        devShells = {
          default = pkgs.mkShell {
            inherit (pre-commit-check) shellHook;
            buildInputs =
              ciPackages
              ++ (with pkgs; [
                haskellPackages.cabal-fmt
                hyperfine
                nodejs
                typescript-language-server
                valgrind
                kdePackages.kcachegrind
              ])
              ++ lib.optionals pkgs.stdenv.isLinux [
                pkgs.perf
                pkgs.flamegraph
              ]
              ++ pre-commit-check.enabledPackages;
            env = corpusEnv;
          };

          # Minimal shell used by .github/workflows/test.yml: only the tools the
          # just check / test / fmt-check recipes invoke, none of the local
          # profiling/editor tooling and no git-hook install, to keep the CI
          # store closure (and its cache) small.
          ci = pkgs.mkShell {
            buildInputs = ciPackages;
            env = corpusEnv;
          };
        };
      }
    ))
    // {
      # Single source of truth for test/runners/gen-corpus.sh's opt-in multi-version
      # matrix (`gen-corpus.sh <lang> all`). Attr names resolve against the pinned
      # nixpkgs, so bumping nixpkgs may require adjusting them. A plain string list,
      # not built packages, so `nix flake check`/CI never realise the GHC closures.
      ghcVersions = [
        "ghc910"
        "ghc912"
        "ghc914"
      ];
    };
}
