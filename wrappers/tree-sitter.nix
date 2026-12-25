{
  pkgs,
  permeance,
  configPath,
}:

# A `tree-sitter` CLI wrapped so `tree-sitter highlight <file>` renders ANSI,
# tree-sitter-accurate syntax colour with ZERO runtime compilation. Consumed by
# the interactive search preview (fm-query preview, packages/fm-query/preview.go),
# which replaced its `bat` highlighter with this.
#
# Why this shape (established empirically against this pin, tree-sitter 0.26.11):
#
#   * The CLI won't use a grammar dir's prebuilt parser -- given a parser-directory
#     it insists on grammar *source* (`src/grammar.json` + `parser.c`) and would
#     rebuild (needs a runtime `cc`). Its one escape hatch is `TREE_SITTER_LIBDIR`:
#     a flat dir of `<name>.<so|dylib>` it dlopens directly (the extension is the
#     host's -- `.so` on Linux, `.dylib` on macOS). nixpkgs' `builtGrammars.<attr>/parser`
#     is exactly such a prebuilt object (ELF on Linux, Mach-O on macOS; ABI 13-15,
#     which the 0.26.11 runtime accepts), so we point LIBDIR at those under the host's
#     extension and compile nothing, at build or run.
#
#   * It still requires `src/grammar.json` + `parser.c` to exist per grammar, so we
#     drop in a 2-line stub. Its "recompile?" check only fires when a source file's
#     mtime is newer than the `.so`; store files are all mtime=1 and the stubs are
#     stamped epoch-0, so it never shells out to `cc`. (LIBDIR must be `--set`, not
#     `--set-default`: unset it defaults to a ~/.cache path that's a cold tmpfs in
#     the claude sandbox, where the `.so` is absent and every session would recompile.)
#
#   * Everything else the CLI needs -- filename->language detection and the highlight
#     queries -- the grammar *source* already ships (`tree-sitter.json` + `queries/`),
#     so we read detection metadata from it and point at its query files rather
#     than re-emitting them: per query type, the ones its tree-sitter.json lists
#     (typescript's and tsx's take javascript's too, via node_modules/), else its
#     own queries/<type>.scm. The parser's exported symbol name (which the CLI
#     dlopens by) is read from the object with the host's `nm`. `TREE_SITTER_DIR`
#     points the CLI at the generated `config.json` (parser-directories + theme).
#     The metadata keeps each grammar's `injection-regex`: the CLI finds the grammar
#     for an embedded language (an HTML <script>, bash in a Nix string) only by it.
#
# The theme lives in sources/.config/tree-sitter/theme.json (mirroring the user's
# Neovim nightfly colorscheme, resolved capture-by-capture, so the preview matches
# the editor; highlight queries come from each grammar's source). In dev mode
# $PERMEANCE_ROOT points at the working sources/ tree, so the launcher below re-reads
# that file each launch and synthesises the CLI config: colour edits take effect on
# the next preview with no rebuild. The copy read at build time is the fallback
# (bundled mode, or before the file exists). Languages with no grammar (or that ship
# no highlights) aren't detected; the preview falls back to `bat`.

let
  inherit (pkgs) lib;

  ts = pkgs.tree-sitter; # 0.26.11 on this pin
  bg = ts.builtGrammars;

  # Per-object-format knobs. The CLI dlopens `<name>.so` (Linux/ELF) or
  # `<name>.dylib` (macOS/Mach-O) from TREE_SITTER_LIBDIR, so the libdir symlink is
  # named with the host extension. The exported symbol is read with the host's nm:
  # GNU `nm -D` reads the ELF `.dynsym`; llvm-nm reads the Mach-O symbol table (where
  # the symbol carries a leading `_`, stripped in name_of below). Both are given by
  # full path so the object format and tool never mismatch. The `else` branches stay
  # unforced off-platform (lazy `if`), so Linux builds pull in no llvm.
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
  dylibExt = if isDarwin then "dylib" else "so";
  nmCmd = if isDarwin then "${pkgs.llvmPackages.llvm}/bin/llvm-nm" else "${pkgs.binutils}/bin/nm";
  nmArgs = if isDarwin then "--defined-only --extern-only" else "-D --defined-only";

  # Grammars to bundle (all confirmed present in `builtGrammars` on this pin).
  # Detection (scope + file-types) comes from each grammar's own tree-sitter.json;
  # `overrides` below supplies it only for grammars that ship none, or ship wrong
  # metadata. A grammar with no highlights query, or that fails to load, is dropped
  # at build time (-> that file type falls back to `bat`).
  grammars = [
    "bash"
    "c"
    "cmake"
    "css"
    "diff"
    "dockerfile"
    "fish"
    "git-config"
    "git-rebase"
    "gitattributes"
    "gitcommit"
    "go"
    "gomod"
    "html"
    "ini"
    "javascript"
    "json"
    "json5"
    "lua"
    "make"
    "nix"
    "python"
    "rust"
    "sql"
    "toml"
    "tsx"
    "typescript"
    "yaml"
    "zig"
  ];

  # Only the exceptions to what each grammar's own tree-sitter.json provides.
  # dockerfile/fish/gomod ship none; tsx's mislabels it as `.ts` (which would also
  # collide with typescript, whose entry omits `.mts`/`.cts`), and claims
  # typescript's injection-regex, so an injected `typescript` could pick either.
  # `extraFileTypes` extends the grammar's own list: zsh files get the bash grammar
  # (close enough to colour them). The `.so` symbol name is read from the parser
  # with `nm`, so it is never listed here.
  overrides = {
    bash.extraFileTypes = [
      "zsh"
      ".zshrc"
      ".zshenv"
      ".zprofile"
      ".zlogin"
      ".zlogout"
    ];
    dockerfile = {
      scope = "source.dockerfile";
      fileTypes = [
        "dockerfile"
        "Dockerfile"
      ];
    };
    fish = {
      scope = "source.fish";
      fileTypes = [ "fish" ];
    };
    gomod = {
      scope = "source.gomod";
      fileTypes = [ "go.mod" ];
    };
    tsx = {
      scope = "source.tsx";
      fileTypes = [ "tsx" ];
      injectionRegex = "^tsx$";
    };
    typescript.fileTypes = [
      "ts"
      "mts"
      "cts"
    ];
  };

  # Minimal bootstrap fallback -- the full, canonical theme lives in
  # sources/.config/tree-sitter/theme.json. This is used only when that file is
  # absent at build (e.g. before it is first applied); once it exists, readFile
  # below wins. Kept to the core captures so the wrapper still renders something
  # sensible in that window. Colours are truecolor (the CLI emits 24-bit RGB).
  defaultTheme = {
    keyword = {
      color = "#c792ea";
      italic = true;
      bold = true;
    };
    string = {
      color = "#ecc48d";
      italic = true;
    };
    comment = "#7c8f8f";
    function = {
      color = "#82aaff";
      italic = true;
    };
    type = "#21c7a8";
    number = "#f78c6c";
  };

  # sources/.config/tree-sitter/theme.json is the source of truth: read here for the
  # baked default (readFile ties the build to its content) and re-read live by the
  # launcher in dev mode. Guarded so the wrapper still builds before the file exists.
  themeFile = configPath + "/.config/tree-sitter/theme.json";
  baseThemeJSON =
    if builtins.pathExists themeFile then builtins.readFile themeFile else builtins.toJSON defaultTheme;

  # Build-time assembly. One grammar dir per language, each reusing the grammar
  # source's own tree-sitter.json metadata + query files (by path), plus a stub
  # src/ and the parser `.so` in the libdir. No compiler, no query rewriting.
  bundle =
    pkgs.runCommand "tree-sitter-bundle"
      {
        nativeBuildInputs = [
          pkgs.python3
          ts # `highlight --scope` to validate each grammar loads at build time
        ];
        theme = baseThemeJSON;
        parsers = lib.concatMapStringsSep " " (a: "${a}=${bg."tree-sitter-${a}"}/parser") grammars;
        srcs = lib.concatMapStringsSep " " (a: "${a}=${bg."tree-sitter-${a}".src}") grammars;
        overrides = builtins.toJSON overrides;
        # nm binary + flags + libdir extension for the host object format (see let-block).
        inherit nmCmd nmArgs dylibExt;
      }
      ''
        mkdir -p $out/grammars $out/libdir $out/tsdir
        python3 - <<'PY'
        import os, json, shutil, subprocess

        out = os.environ["out"]
        parsers = dict(x.split("=", 1) for x in os.environ["parsers"].split())
        srcs = dict(x.split("=", 1) for x in os.environ["srcs"].split())
        overrides = json.loads(os.environ["overrides"])
        theme = json.loads(os.environ["theme"])
        nm = [os.environ["nmCmd"], *os.environ["nmArgs"].split()]
        dylib_ext = os.environ["dylibExt"]

        def name_of(parser):
            # The CLI dlopens libdir/<name>.<dylib_ext> and calls tree_sitter_<name>(),
            # so <name> must be the parser's real exported symbol (git-config's is
            # git_config, etc.) -- read it rather than guess from the attr. nm prints
            # one symbol per line, symbol in the last field, with a leading `_` on
            # Mach-O (stripped here). Among all tree_sitter_* symbols the language
            # entrypoint is the shortest: a grammar with an external scanner also
            # exports strictly longer tree_sitter_<name>_external_scanner_* symbols,
            # which must not shadow it (so pick by length, not nm's line order).
            syms = subprocess.check_output(nm + [parser]).decode()
            cands = []
            for line in syms.splitlines():
                parts = line.split()
                if parts and parts[-1].lstrip("_").startswith("tree_sitter_"):
                    cands.append(parts[-1].lstrip("_")[len("tree_sitter_"):])
            if not cands:
                raise SystemExit("no tree_sitter_* symbol in " + parser)
            return min(cands, key=len)

        # Override keys -> the tree-sitter.json keys they stand for.
        regexes = {
            "injectionRegex": "injection-regex",
            "contentRegex": "content-regex",
            "firstLineRegex": "first-line-regex",
        }

        def meta(attr, src):
            # scope, file-types and the regexes: an override if given, else the
            # grammar's own tree-sitter.json (absent for a few grammars -> they
            # need an override), taking the entry with the override's scope when
            # it ships several (typescript's: ts, tsx, flow).
            m = dict(overrides.get(attr, {}))
            tj = f"{src}/tree-sitter.json"
            if os.path.exists(tj):
                gs = json.load(open(tj))["grammars"]
                g = next((x for x in gs if x.get("scope") == m.get("scope")), gs[0])
                m.setdefault("scope", g.get("scope"))
                m.setdefault("fileTypes", g.get("file-types", []))
                for key, tkey in regexes.items():
                    if g.get(tkey):
                        m.setdefault(key, g[tkey])
                m["queries"] = {q: g[q] for q in ("highlights", "injections", "locals") if g.get(q)}
            m["fileTypes"] = m.get("fileTypes", []) + m.pop("extraFileTypes", [])
            m.setdefault("queries", {})
            return m

        def resolve(attr, path):
            # A query path from tree-sitter.json, relative to the grammar's source.
            # node_modules/tree-sitter-<x>/ names another grammar's source: that is
            # how typescript and tsx take javascript's queries.
            dep = "node_modules/tree-sitter-"
            if path.startswith(dep):
                x, rest = path[len(dep):].split("/", 1)
                return f"{srcs[x]}/{rest}" if x in srcs else None
            return f"{srcs[attr]}/{path}"

        def build(attr):
            name = name_of(parsers[attr])
            m = meta(attr, srcs[attr])
            qdir = f"{srcs[attr]}/queries"
            # Per query type, the files the grammar's tree-sitter.json lists, in
            # order (typescript's highlights: its own, then javascript's), else its
            # own queries/<type>.scm. `own` alone is the fallback should the listed
            # ones not load.
            own = {q: f"queries/{q}.scm" for q in ("highlights", "injections", "locals")
                   if os.path.exists(f"{qdir}/{q}.scm")}
            listed = dict(own)
            for q, paths in m["queries"].items():
                paths = [resolve(attr, p) for p in ([paths] if isinstance(paths, str) else paths)]
                paths = [p for p in paths if p and os.path.exists(p)]
                if paths:
                    listed[q] = paths
            if not (m.get("scope") and m.get("fileTypes")) or "highlights" not in listed:
                return None
            gd = f"{out}/grammars/tree-sitter-{attr}"
            os.makedirs(f"{gd}/src")
            os.symlink(qdir, f"{gd}/queries")  # reuse the grammar's own queries verbatim
            # The CLI insists a src/ exists; stamp epoch-0 so its mtime never trips the
            # "recompile?" check (the real .so comes from the libdir -- see header).
            open(f"{gd}/src/grammar.json", "w").write(json.dumps({"name": name}))
            open(f"{gd}/src/parser.c", "w").write("")
            os.utime(f"{gd}/src/grammar.json", (0, 0))
            os.utime(f"{gd}/src/parser.c", (0, 0))
            g = {"name": name, "scope": m["scope"], "file-types": m["fileTypes"]}
            g.update({tkey: m[key] for key, tkey in regexes.items() if m.get(key)})

            def write(queries):
                open(f"{gd}/tree-sitter.json", "w").write(
                    json.dumps({"grammars": [dict(g, **queries)], "metadata": {"version": "0.0.1"}})
                )

            write(listed)
            os.symlink(parsers[attr], f"{out}/libdir/{name}.{dylib_ext}")
            fallback = (lambda: write(own)) if listed != own and "highlights" in own else None
            return {"name": name, "scope": m["scope"], "fallback": fallback}

        built = {attr: build(attr) for attr in srcs}

        open(f"{out}/tsdir/config.json", "w").write(json.dumps({
            "parser-directories": [f"{out}/grammars"],
            "theme": theme,
        }))

        # Validate each grammar loads against this exact CLI + pinned parser (a
        # prebuilt query can reference a node type the pinned grammar lacks); drop any
        # that don't so the file type falls back to bat instead of erroring.
        tmp = os.environ["TMPDIR"]
        cenv = dict(
            os.environ,
            HOME=tmp,
            XDG_CACHE_HOME=f"{tmp}/cache",
            TREE_SITTER_LIBDIR=f"{out}/libdir",
            TREE_SITTER_DIR=f"{out}/tsdir",
        )
        os.makedirs(cenv["XDG_CACHE_HOME"], exist_ok=True)
        open(f"{tmp}/probe", "w").write("x\n")

        def loads_ok(scope):
            r = subprocess.run(
                ["tree-sitter", "highlight", "--scope", scope, f"{tmp}/probe"],
                env=cenv,
                capture_output=True,
            )
            return b"Error" not in r.stderr

        dropped = []
        for attr in srcs:
            m = built[attr]
            if m is None:
                dropped.append(attr)
                continue
            if not loads_ok(m["scope"]) and m["fallback"]:
                # Another grammar's queries can name a node type this pin's parser
                # lacks: keep the grammar's own rather than lose it.
                m["fallback"]()
                print(f"{attr}: its listed queries do not load, kept its own")
            if not loads_ok(m["scope"]):
                shutil.rmtree(f"{out}/grammars/tree-sitter-{attr}", ignore_errors=True)
                os.remove(f"{out}/libdir/{m['name']}.{dylib_ext}")
                dropped.append(attr)
        print("grammars active:", sorted(a for a in srcs if a not in dropped))
        print("dropped:", sorted(dropped))
        PY
      '';

  # The wrapped binary. TREE_SITTER_LIBDIR (baked; must be set, see header) makes the
  # CLI dlopen the prebuilt parsers. For the theme: in dev mode $PERMEANCE_ROOT points
  # at the working sources/ tree, so read .config/tree-sitter/theme.json there and
  # synthesise config.json (parser-directories is a store path, so it can't live in
  # the static sources file) -- colour edits then need no rebuild. The synthesised
  # config is cached per bundle and rebuilt only when theme.json is newer than it.
  # Otherwise, or when the cache can't be written (read-only, as in the claude
  # sandbox), the config baked into the bundle is used.
  launcher = pkgs.writeShellApplication {
    name = "tree-sitter";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      export TREE_SITTER_LIBDIR=${bundle}/libdir
      export TREE_SITTER_DIR=${bundle}/tsdir

      # refresh DIR THEME: (re)write DIR/config.json for THEME; fails without
      # leaving anything behind.
      refresh() {
        mkdir -p "$1" 2>/dev/null || return 1
        tmp=$(mktemp "$1/config.XXXXXX" 2>/dev/null) || return 1
        if {
          printf '{"parser-directories":["%s"],"theme":' "${bundle}/grammars"
          cat "$2"
          printf '}\n'
        } >"$tmp" 2>/dev/null && mv -f "$tmp" "$1/config.json"; then
          return 0
        fi
        rm -f "$tmp"
        return 1
      }

      theme="''${PERMEANCE_ROOT:-}/.config/tree-sitter/theme.json"
      if [ -n "''${PERMEANCE_ROOT:-}" ] && [ -f "$theme" ]; then
        dir="''${XDG_CACHE_HOME:-''${HOME:-/tmp}/.cache}/fm-tree-sitter/${baseNameOf bundle}"
        if [ "$dir/config.json" -nt "$theme" ] || refresh "$dir" "$theme"; then
          export TREE_SITTER_DIR="$dir"
        fi
      fi

      exec ${ts}/bin/tree-sitter "$@"
    '';
  };

  self =
    pkgs.runCommand "tree-sitter"
      {
        passthru.tests.smoke = permeance.tests.mkSmoke {
          name = "tree-sitter";
          description = "Verify the wrapped tree-sitter highlights via the baked libdir, embedded languages, TypeScript's inherited JavaScript queries and zsh files included, and keeps the baked config when the dev-mode cache is read-only";
          script = ''
            sample="$TMPDIR/sample.nix"
            printf 'let x = { a = "hi"; }; in x.a\n' > "$sample"
            if ${self}/bin/tree-sitter highlight "$sample" 2>/dev/null | grep -q $'\033\['; then
              ok "nix sample highlighted with ANSI (prebuilt libdir loaded, no cc)"
            else
              fail "no ANSI in tree-sitter highlight output (libdir/TREE_SITTER_DIR wiring?)"
            fi

            # A second, unrelated grammar proves the multi-language libdir wiring.
            gosample="$TMPDIR/sample.go"
            printf 'package main\nfunc main() { _ = 1 }\n' > "$gosample"
            if ${self}/bin/tree-sitter highlight "$gosample" 2>/dev/null | grep -q $'\033\['; then
              ok "go sample highlighted with ANSI"
            else
              fail "go sample not highlighted"
            fi

            # HTML hands a <script> body to the JavaScript grammar, found by its
            # injection-regex: without it the body has no colour at all.
            html="$TMPDIR/page.html"
            printf '<script>\nvar x = 1;\n</script>\n' > "$html"
            if ${self}/bin/tree-sitter highlight -q "$html" 2>/dev/null | sed -n 2p | grep -q $'\033\['; then
              ok "a <script> body in HTML is highlighted as JavaScript"
            else
              fail "a <script> body in HTML is not highlighted (injection-regex dropped?)"
            fi

            # typescript's tree-sitter.json takes its base highlights from
            # javascript's (node_modules/tree-sitter-javascript/): without them a
            # .ts file's comments and keywords stay uncoloured.
            tsfile="$TMPDIR/sample.ts"
            printf '// note\nconst x = 1;\n' > "$tsfile"
            if ${self}/bin/tree-sitter highlight -q "$tsfile" 2>/dev/null | sed -n 1p | grep -q $'\033\['; then
              ok "a TypeScript comment is highlighted (javascript's queries inherited)"
            else
              fail "a TypeScript comment is not highlighted (javascript's queries not inherited?)"
            fi

            zshrc="$TMPDIR/.zshrc"
            printf 'if true; then echo hi; fi\n' > "$zshrc"
            if ${self}/bin/tree-sitter highlight -q "$zshrc" 2>/dev/null | grep -q $'\033\['; then
              ok ".zshrc is highlighted with the bash grammar"
            else
              fail ".zshrc is not highlighted"
            fi

            # Dev mode with a cache it can't write (read-only, as in the claude
            # sandbox) keeps the baked config instead of failing.
            mkdir -p "$TMPDIR/root/.config/tree-sitter" "$TMPDIR/rocache/fm-tree-sitter"
            printf '{"keyword": "#ff0000"}\n' > "$TMPDIR/root/.config/tree-sitter/theme.json"
            chmod 555 "$TMPDIR/rocache/fm-tree-sitter"
            if PERMEANCE_ROOT="$TMPDIR/root" XDG_CACHE_HOME="$TMPDIR/rocache" \
              ${self}/bin/tree-sitter highlight "$sample" 2>/dev/null | grep -q $'\033\['; then
              ok "dev mode with a read-only cache still highlights"
            else
              fail "dev mode with a read-only cache does not highlight"
            fi
          '';
        };
      }
      ''
        mkdir -p $out/bin
        ln -s ${launcher}/bin/tree-sitter $out/bin/tree-sitter
      '';
in
self
