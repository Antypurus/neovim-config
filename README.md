# nvim config

Neovim ≥ 0.12 on Linux, macOS and Windows. Built for C++, Rust, Python and
shell/PowerShell scripting. It runs on two kinds of machine: networked
(home) and air-gapped (work dev boxes).

## Plugins (17 repos + 15 themes)

| Plugin | Why |
|---|---|
| `vim.pack` (built in) | Plugin manager. Nothing to bootstrap. Lockfile pins exact commits. |
| snacks.nvim | Picker (fastest pure-Lua option, no external binaries needed), file explorer, notifier, big-file guard, LSP reference highlight. |
| mini.nvim | Statusline, icons, key hints, surround, textobjects, TODO highlighting. One repo, many modules. |
| nvim-lspconfig | Server definitions only. Costs nothing until a server starts. |
| nvim-treesitter (+ textobjects) | Queries/installer. Function/class/parameter motions, textobjects, swaps. |
| rustaceanvim | rust-analyzer management, runnables, macro expansion, debuggables. |
| blink.cmp (+ friendly-snippets) | Completion with a native Rust fuzzy matcher. Snippets via the built-in `vim.snippet`. |
| conform.nvim | Formatting. |
| render-markdown.nvim | Markdown rendered in the buffer (headings, tables, code blocks, checkboxes, callouts). Loaded when the first Markdown file opens; raw text in insert mode and on the cursor line. |
| vim-wakatime | Time tracking. Loaded after startup, per machine: on when online, off when offline (`time_tracking` in `local.lua`). `:WakaTimeApiKey` once; today's total in the statusline, `<leader>tw`. |
| cord.nvim | Discord Rich Presence (file, project, idle). Loaded after startup, per machine: on when online, off when offline (`discord` in `local.lua`). Downloads its server binary on first run; reconnects when Discord starts later. `<leader>tp` hides/shows it. |
| overseer.nvim | Task runner: commands and builds as tracked tasks with live logs, status, notifications, quickfix errors, re-run. |
| neogen | Doc comments from tree-sitter: Doxygen (C/C++), rustdoc, Google docstrings (Python), Google shell style, EmmyLua. |
| gitsigns.nvim | Git hunks and blame. |
| nvim-dap + nvim-dap-view | Debugging C/C++/Rust (codelldb or lldb-dap) and Python (debugpy). |
| 15 theme repos | tokyonight (default), catppuccin, nightfox, flexoki, moonfly, material, nord, nordic, cyberdream, dark_flat, github, ayu, sonokai, codedark, vscode. Installed and downloaded offline like plugins, but only the active one is loaded at startup. `<leader>tc` / `:Themes` picks with live preview, and the choice is saved per machine. |

No mason: language servers and tools come from the system, so the same setup
works offline and on every OS. Each server is enabled only if its binary is on
`$PATH`.

## Layout

```
init.lua                      entry point (safe to re-run: that is how reload works)
local.lua                     per-machine settings, gitignored (see local.lua.example)
nvim-pack-lock.json           exact plugin revisions (written by vim.pack, commit it)
pack-manifest.json            exact download URLs for offline boxes (auto-generated, commit it)
lua/config/
  options keymaps autocmds ui lsp
  pack.lua                    plugin loader: vim.pack online, plain packadd offline
  reload.lua                  <leader>rr in-place reload, <leader>rR full restart
  marks.lua                   harpoon-style per-project file marks (no plugin)
  search.lua                  repo search with exact/regex ↔ fuzzy mode swap
  fold.lua                    on-demand function folding (<A-->/<A-+>)
  todo.lua                    TODO keywords: highlighting + search + ]t/[t
  diagrams.lua                Mermaid / PlantUML / Graphviz: inline images, preview split
  diagram_render.lua          diagram source -> png/svg/text (also used by scripts/render-diagram.lua)
  extfilter.lua               <A-e> file-type filter for pickers
  run.lua                     <F5> project run command (:RunSet / :RunReset)
  terminal.lua                toggleable terminals (snacks.terminal)
  offline.lua                 manifest / fetch / install / status logic (cross-platform)
  plugins/spec.lua            the plugin + tree-sitter parser list (plain data)
  plugins/*.lua               one file per plugin, skips itself if the plugin is missing
scripts/offline.lua           CLI for the offline workflow (`nvim -l scripts/offline.lua`)
scripts/codelldb.lua          install/update codelldb (`nvim -l scripts/codelldb.lua`, `--from x.vsix` offline)
```

## Reloading

| | |
|---|---|
| `<leader>rr` / `:ConfigReload` | In place, tens of ms. Unloads all `config.*` modules and re-runs `init.lua`. Keymaps and augroups the config created are cleared first, so deleted ones disappear. |
| `<leader>rR` / `:restart` | Full process restart. Buffers, windows and cwd are restored. Use it after plugin installs/updates, new parsers, or changes to blink/snacks `setup()` options (those plugins only allow setup once per session). |

Set `auto_reload = true` in `local.lua` to reload on every save of a config file.

Rules for new code (they keep reload working): create augroups with
`{ clear = true }`, create global maps with `require("config.util").map`, and
load plugins lazily with `require("config.util").lazy(name, events, fn)`.

## Latency

* About 40 ms to the first screen when opening a C++ file (`nvim --startuptime`).
* Completion, git, formatter, debugger, picker and explorer load on first use.
* The first file of each language compiles its tree-sitter queries after the
  first frame is drawn. That is about 120 ms for C++, and it never blocks
  opening the file.
* Files over 1 MB skip tree-sitter, LSP extras and reference highlighting.
* blink.cmp matches with its native library. Without it, blink falls back to
  Lua silently.

## Home (online)

Start nvim. `vim.pack` installs anything missing at the locked revision.

* Add or remove a plugin: edit `lua/config/plugins/spec.lua`, then `<leader>rR`.
* Update: `:PackUpdate` (review the diff, `:w` to accept), then `<leader>rR`.
* Status: `:PackStatus`.
* Tree-sitter parsers install in the background after startup. This needs the
  `tree-sitter` CLI and a C compiler.

Each of these regenerates `pack-manifest.json`. Commit it with the lockfile.

## Work (offline)

Offline mode switches on by itself once `scripts/offline.lua install` has run on
the machine: it leaves `stdpath("data")/offline-install.json`. (Also possible:
`offline = true` in `local.lua`, or `NVIM_OFFLINE=1`. `offline = false` or
`NVIM_OFFLINE=0` overrides the marker.) In offline mode nvim never runs git and
never touches the network.

### Easiest: one zip through a GitHub release

At home (online), build one zip with everything for the work machine's
platform: plugins, parser sources, blink's library, the tools and codelldb.
Parsers that must be generated from their grammar (latex) are generated here,
so the work machine needs only a C compiler, not the tree-sitter CLI.

```sh
# commit + push the config first: the bundle matches its pack-manifest.json
nvim -l scripts/offline.lua bundle --triple x86_64-pc-windows-msvc            # -> nvim-offline-x86_64-pc-windows-msvc.zip
nvim -l scripts/offline.lua bundle --triple x86_64-pc-windows-msvc --upload offline-2026-12   # same, and attach it to that release (gh CLI)
nvim -l scripts/offline.lua bundle --triple x86_64-pc-windows-msvc,x86_64-unknown-linux-gnu   # several platforms
```

Downloads are cached in `stdpath("cache")/offline-bundle/<triple>`, so a rebuild
only fetches what changed. Without `--upload`, create the release on GitHub and
attach the zip by hand. The command prints the `wget` line to use.

On the work machine, pull the config, then:

```sh
wget https://github.com/Antypurus/neovim-config/releases/download/<tag>/nvim-offline-x86_64-pc-windows-msvc.zip
nvim -l scripts/offline.lua install nvim-offline-x86_64-pc-windows-msvc.zip
```

`install` takes the zip directly. It warns if the zip was made for another
platform, or from a config whose plugin versions differ from the one checked out.
It also installs codelldb from the zip.

### By hand

Get the downloads. Every URL is pinned to an exact revision in `pack-manifest.json`:

```sh
# a) the box can use an HTTP proxy with curl:
https_proxy=http://proxy:port nvim -l scripts/offline.lua fetch ~/nvim-dl

# b) download by hand through the proxy: print the list, save every file into one dir
nvim -l scripts/offline.lua urls                  # file names don't matter
nvim -l scripts/offline.lua urls --triple x86_64-pc-windows-msvc   # list for another OS

# c) fetch on any online machine and carry the dir over:
nvim -l scripts/offline.lua fetch ~/nvim-dl --triple x86_64-unknown-linux-gnu
```

`--triple` picks blink's native library (default: this machine). The choices
are `x86_64|aarch64-unknown-linux-gnu|musl`, `x86_64|aarch64-apple-darwin`,
`x86_64|aarch64-pc-windows-msvc`, or `none`.

Then install and check:

```sh
nvim -l scripts/offline.lua install ~/nvim-dl
nvim -l scripts/offline.lua status
```

`install` does the following:

* Unpacks plugins into `stdpath("data")/site/pack/vendor/opt`. Archives are
  matched by their contents, not their file names. Plugins that are no longer
  in the spec get removed.
* Places blink's prebuilt library.
* Unpacks pinned tools (**lazygit**, **plantuml** native build, **mermaid-ascii**)
  into `stdpath("data")/bin`, which the config puts on PATH. Each is optional.
  `nvim -l scripts/offline.lua tools [dir]` does only this step (online too).
* Compiles each tree-sitter parser and copies its queries. Up-to-date parsers
  are skipped.

Requirements per OS:

| | Archive tool | C compiler (first one found; `$CC` overrides, e.g. `CC="zig cc"`) |
|---|---|---|
| Linux | `tar` (`unzip` only for .zip) | cc, clang, gcc, zig |
| macOS | `tar` (built in) | cc/clang (Xcode CLT), gcc, zig |
| Windows 10+ | `tar.exe`, `curl.exe` (built in) | cl (run from a VS Developer prompt), clang, gcc (MinGW), zig |

To update the work box: update at home, commit `nvim-pack-lock.json` and
`pack-manifest.json`, pull on the box, then run the fetch/urls and install
steps again.

## Tools to install per machine

Each server is enabled only if found on `$PATH`. Where a language lists two,
the first one found wins. `:LspServers` shows what this machine picked.

| Language | LSP | Format (`<leader>ff`) | Terminal | `<C-/>` (or `<leader>tt`) toggle bottom terminal, works from inside it; `<leader>t1`-`t3` separate terminals; `<leader>tF` floating; `<Esc><Esc>` to scroll/search/copy output |
| Tasks / logs | `<leader>oc` run a shell command, `<leader>or` run a template (cargo, make, npm, just, VS Code tasks.json, CMake configure/build/ctest, go build/test/vet/run, pytest, current script), `<leader>ot` task list with status + logs, `<leader>oo` last log (float), `<leader>ol` re-run last, `<leader>oq` errors to quickfix, `<leader>oa` task actions. Live log docks at the bottom; on failure the parsed errors open to the right of the log in the same panel (focus stays in your editor); `<Esc><Esc>` in the panel closes it |
| Debug |
|---|---|---|---|
| C/C++ | `clangd` (needs `compile_commands.json`) | `clang-format` (manual: `<leader>ff`) | `codelldb` or `lldb-dap` |
| Rust | `rust-analyzer` (`rustup component add rust-analyzer`) | `rustfmt` | `codelldb` or `lldb-dap` |
| Python | `basedpyright` (or `pyright`) + `ruff` | `ruff` | `debugpy` |
| Go | `gopls` | `goimports` (else `gofmt`) | `dlv` |
| TS/JS | `vtsls` (else `typescript-language-server`) + `vscode-eslint-language-server` | `prettierd` (else `prettier`) | |
| HTML / CSS / SCSS / JSON | `vscode-{html,css,json}-language-server` | `prettierd` / `prettier` | |
| YAML | `yaml-language-server` | `prettierd` / `prettier` | |
| Docker | `docker-language-server` (else `docker-langserver` + `docker-compose-langserver`) | | |
| SQL | `sqls` (connections via its `config.yml`), `postgres-language-server` for Postgres projects | `sql-formatter` (else `pg_format`) | |
| CMake | `neocmakelsp` (else `cmake-language-server`) | `gersemi` (else `cmake-format`) | |
| Shell | `bash-language-server` | `shfmt` | |
| TOML / Lua | `taplo`, `lua-language-server` | `taplo`, `stylua` | |

Typical installs (they work the same on all three OSes when the language toolchain is present):

```sh
npm i -g @vtsls/language-server vscode-langservers-extracted yaml-language-server \
         @microsoft/compose-language-service dockerfile-language-server-nodejs \
         bash-language-server prettier @fsouza/prettierd sql-formatter
go install golang.org/x/tools/gopls@latest golang.org/x/tools/cmd/goimports@latest \
           github.com/sqls-server/sqls@latest github.com/go-delve/delve/cmd/dlv@latest \
           github.com/docker/docker-language-server/cmd/docker-language-server@latest
cargo install neocmakelsp taplo-cli --locked
rustup component add rust-analyzer
pip install basedpyright ruff debugpy        # or: uv tool install ...
```

Indentation follows each ecosystem: tabs for C/C++/Go/Lua, 4 spaces for
Python/Rust/SQL/CMake/Dockerfile, 2 spaces for web/JSON/YAML. A project's
`.editorconfig` overrides all of it.

Also install `rg` (grep) and `fd` (faster file listing). Without them, the
picker falls back to slower built-in methods.

## Diagrams

Mermaid, PlantUML (UML), Graphviz and SVG, in three ways depending on the terminal:

* **Inline in Markdown** (Ghostty, kitty, rex, WezTerm: the kitty graphics
  protocol). ```` ```mermaid ````, ```` ```plantuml ```` / `puml` / `uml`, and
  ```` ```dot ```` and ```` ```svg ```` blocks are drawn as images below the code, and so are
  `$math$`, `$$math$$` and image links (including `.svg`). `<leader>ti` turns this off/on per buffer.
* **Preview split** (`<leader>cv`, on any OS): the diagram under the cursor
  opens on the right and redraws on save. A diagram is a whole
  `.puml`/`.mmd`/`.dot`/`.svg` file, a fenced block in Markdown,
  `@startuml … @enduml` anywhere (including inside code comments), or an
  `<svg>` element in HTML/JSX/TSX. `.svg` files stay editable XML: edit on the
  left, save, and the render on the right updates. It shows an
  image where the terminal can, otherwise text art (PlantUML sequence diagrams,
  Mermaid flowcharts/sequence diagrams). If neither is possible it opens the
  system viewer.
* **System viewer** (`<leader>cV`): svg in the OS viewer, for zooming.

Windows Terminal and Alacritty can't show images (Windows Terminal only has
sixel, which snacks doesn't support), so on Windows you get the text preview and
the system viewer until you switch to rex.

| Tool | For | Install |
|---|---|---|
| `plantuml` | PlantUML (native build, no Java) | `nvim -l scripts/offline.lua tools` (also offline). Intel Mac: `brew install plantuml` |
| `mermaid-ascii` | Mermaid as text | `nvim -l scripts/offline.lua tools` |
| `mmdc` | Mermaid as images | `npm i -g @mermaid-js/mermaid-cli` (downloads Chromium; skip on offline boxes) |
| `dot` | Graphviz | `brew/apt/winget install graphviz` |
| `rsvg-convert` | SVG (accurate; else ImageMagick's weaker SVG reader) | `brew install librsvg`, `apt install librsvg2-bin`, Windows: `scoop install librsvg` / MSYS2 |
| ImageMagick | any image in the terminal | `brew/apt/winget install imagemagick` |
| `pdflatex` or `tectonic` | `$math$` (also needs the `latex` tree-sitter parser, which is in the parser list, and Ghostscript, which ImageMagick uses to read PDFs) | TeX distribution (MacTeX / TeX Live / MiKTeX), or `tectonic` alone |

`images = false` in `local.lua` turns terminal images off; `true` forces them
on when detection fails (e.g. inside tmux started from another terminal).

OS notes:

* **Windows:** if `pwsh` is installed it becomes `'shell'`. System clipboard
  needs `win32yank.exe` on PATH (or a terminal with OSC 52).
* **macOS:** `<A-…>` mappings need the terminal to send Option as Meta.
* **Linux:** clipboard needs `wl-clipboard` or `xclip`. Over SSH, OSC 52 is used.

## Key map (leader = space)

| Group | Keys |
|---|---|
| Markdown | Rendered automatically in normal mode; `<leader>tm` toggle for the buffer, `<leader>tM` side-by-side raw/rendered preview |
| TODOs | `<leader>st` all TODO/FIXME/HACK/BUG/NOTE/PERF/WARN/XXX in the repo (type to filter), `<leader>sT` current file, `]t`/`[t` next/previous |
| Filter by file type | `<A-e>` inside the file, grep, repo-search and TODO pickers: presets (C/C++, Rust, Python, Go, TS/JS, …), this file's type, or custom (`cpp h *.inl !*_test.go`). The filter shows in the title and survives `<Tab>` mode swaps |
| Search | `<C-f>` search in file, `<C-S-f>` search whole repo (visual: selection; inside it `<Tab>` swaps exact/regex ↔ fuzzy, `<A-r>` regex ↔ literal), `<C-o>` file picker (modal), `<leader><leader>` smart find, `sf` files, `sg` grep, `sw` word, `s/` lines, `sb` buffers, `s.` recent, `ss`/`sS` symbols, `sd`/`sD` diagnostics, `sk` keymaps, `sh` help, `su` undo, `sr` resume |
| Files | `<C-n>` toggle file tree (right side, shows dotfiles and gitignored files), `<F1>` focus tree + reveal current file, `<leader>e` = `<C-n>` |
| Marks (harpoon-style) | `<leader>a` mark/unmark file, `<C-e>` menu (edit list: `dd` remove, move lines to reorder, `<CR>` open), `<leader>1`…`9` jump, `]m`/`[m` cycle. Per git repo, stored in `stdpath("data")/marks/` |
| LSP | `gd` def, `gD` decl, `grr` refs, `gri` impl, `grt` type, `grc`/`grC` call hierarchy, `K` hover, `<F2>`/`<leader>cr` rename, `<leader>ca` action, `<F4>`/`<leader>ch` header↔source, `<leader>th` inlay hints, `]]`/`[[` next/prev reference |
| Code | `<leader>cd` doc comment for symbol under cursor, `<leader>cF` file doc comment (`<Tab>`/`<S-Tab>` between placeholders), `<leader>ff` (or `<leader>cf`) format buffer/selection, `<leader>tf` toggle format-on-save (off by default), `<leader>cs`/`cS` swap parameter. Rust: `cR` run, `cD` debug, `cT` test, `cm` expand macro, `ce` explain error |
| Motions | `]f`/`[f` function (also `<C-Down>`/`<C-Up>`), `]F`/`[F` function end, `]k`/`[k` class, `]a`/`[a` parameter, `]h`/`[h` git hunk |
| Folding | `<A-->` collapse enclosing function (repeat: next enclosing function), `<A-+>` / `<A-=>` expand. Built-ins `zo`/`zc`/`zR` still work on these folds |
| Textobjects | `aF`/`iF` function, `ac`/`ic` class, `ao`/`io` conditional/loop, `ih` hunk, plus mini.ai builtins (`a(`, `aq`, `aa`, …) |
| Git | `<leader>gg` lazygit (commit, stage, branches, rebase, conflicts, push), `<leader>gf` file history, `<leader>gL` repo log, `<leader>go` open on remote, `<leader>gs` stage, `gr` reset, `gp` preview, `gb`/`gB` blame, `gd` diff, `gS` status, `gl` file log |
| Run | `<F5>` run the project's command as a task (live log in the build panel, parsed errors, `<F5>` again restarts). Command: remembered per project (`:RunSet [cmd]`, `<leader>os`, or answer the first `<F5>` prompt), else `vim.g.run_command` from the project's `.nvim.lua`/`.nvimrc`, else asked. `:RunReset` forgets it. `%` = current file |
| Debug | `<S-F5>` continue/start (in Rust: pick binary/test, cargo builds it, then debugs), `<F9>` breakpoint, `<F10>`/`<F11>`/`<S-F11>` step, `<leader>d…` (`b` `B` `C` `e` `l` `r` `t` `v`) |
| Quickfix | `<leader>qf` toggle the quickfix list (beside the build output when the build panel is open), `]q`/`[q` next/previous entry, `<leader>sq` entries in a picker, `<leader>ql` diagnostics to the location list |
| Diagrams | `<leader>cv` preview diagram under cursor (again: close), `<leader>cV` open in system viewer, `<leader>ti` toggle inline images, `:Diagram [preview|open|text]` |
| Other | `<C-s>` save, `<A-Up>`/`<A-Down>` move lines, `<leader>vs`/`hs` split, `<leader>tc` theme picker, `<leader>tp` toggle Discord presence, `<leader>n` notification history, `<leader>rr`/`rR` reload/restart |
