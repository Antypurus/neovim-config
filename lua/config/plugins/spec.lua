-- The single list of plugins. This file is plain data. It is read by both the
-- runtime loader (config.pack) and the offline tooling (scripts/offline.lua),
-- so it must not require anything except `vim`.
--
-- After adding or removing a plugin:
--   home: <leader>rR. vim.pack installs it and updates nvim-pack-lock.json and
--         pack-manifest.json. Commit both files.
--   work: pull, then `nvim -l scripts/offline.lua fetch|urls` + `install`.
--
-- Every plugin must be a GitHub repo (offline downloads use GitHub's source archives).

local gh = function(repo) return "https://github.com/" .. repo end

local M = {}

M.plugins = {
	-- Core UI / workflow ------------------------------------------------------
	-- snacks: picker, file explorer, notifier, bigfile, LSP word highlight
	{ src = gh("folke/snacks.nvim") },
	-- mini: icons, statusline, key hints, surround, textobjects, TODO highlight
	{ src = gh("nvim-mini/mini.nvim") },

	-- Language support ---------------------------------------------------------
	-- Server definitions only (lsp/*.lua). Loads nothing until a server starts.
	{ src = gh("neovim/nvim-lspconfig") },
	-- Main branches: queries + installer. Parsers are compiled separately.
	{ src = gh("nvim-treesitter/nvim-treesitter"), version = "main" },
	{ src = gh("nvim-treesitter/nvim-treesitter-textobjects"), version = "main" },
	-- Rust: rust-analyzer management, runnables, macro expansion, debugging
	{ src = gh("mrcjkb/rustaceanvim"), version = vim.version.range("9") },

	-- Editing -------------------------------------------------------------------
	-- Pinned to a release tag so the matching prebuilt fuzzy-matcher binary can
	-- be downloaded for offline machines. To update, change the tag.
	{ src = gh("saghen/blink.cmp"), version = "v1.10.2" },
	{ src = gh("rafamadriz/friendly-snippets") },
	{ src = gh("stevearc/conform.nvim") },
	-- Doc comments from tree-sitter: Doxygen, rustdoc, Google docstrings, ...
	{ src = gh("danymat/neogen") },
	{ src = gh("lewis6991/gitsigns.nvim") },

	-- Tasks: run commands/builds as tracked tasks with logs, status and quickfix
	{ src = gh("stevearc/overseer.nvim"), version = vim.version.range("2") },

	-- Markdown rendered in the buffer (headings, tables, code blocks, checkboxes).
	-- Loaded the first time a Markdown file opens (config/plugins/markdown.lua).
	{ src = gh("MeanderingProgrammer/render-markdown.nvim"), data = { lazy = true } },

	-- Time tracking. Loaded after startup, and only where enabled
	-- (config/plugins/wakatime.lua). Off by default on offline machines.
	{ src = gh("wakatime/vim-wakatime"), data = { lazy = true } },

	-- Discord Rich Presence. Loaded after startup, and only where enabled
	-- (config/plugins/discord.lua). Off by default on offline machines.
	{ src = gh("vyfor/cord.nvim"), version = vim.version.range("2"), data = { lazy = true } },

	-- Debugging -----------------------------------------------------------------
	{ src = gh("mfussenegger/nvim-dap") },
	{ src = gh("igorlfs/nvim-dap-view"), version = vim.version.range("1") },
}

-- Colorschemes. Installed like plugins (and downloaded for offline boxes), but
-- they are NOT put on 'runtimepath' at startup: only the active theme is
-- loaded, and the theme picker (<leader>tc) adds the rest when it opens.
-- So 15 themes cost nothing at startup.
M.themes = {
	{ src = gh("folke/tokyonight.nvim") },
	{ src = gh("catppuccin/nvim"), name = "catppuccin" },
	{ src = gh("EdenEast/nightfox.nvim") },
	{ src = gh("kepano/flexoki-neovim"), name = "flexoki" },
	{ src = gh("bluz71/vim-moonfly-colors"), name = "moonfly" },
	{ src = gh("marko-cerovac/material.nvim") },
	{ src = gh("shaunsingh/nord.nvim") },
	{ src = gh("AlexvZyl/nordic.nvim") },
	{ src = gh("scottmckendry/cyberdream.nvim") },
	{ src = gh("sekke276/dark_flat.nvim") },
	{ src = gh("projekt0n/github-nvim-theme") },
	{ src = gh("Shatur/neovim-ayu") },
	{ src = gh("sainnhe/sonokai") },
	{ src = gh("tomasiser/vim-code-dark") },
	{ src = gh("Mofiqul/vscode.nvim") },
}

-- Standalone programs the config uses, pinned like plugins. Online machines
-- normally get them from a package manager. Offline boxes get the release
-- archive through scripts/offline.lua, which unpacks the binary into
-- stdpath("data")/bin (put on PATH by config/options.lua).
-- {os} = linux|darwin|windows, {arch} = x86_64|arm64, {ext} = tar.gz|zip.
-- A tool can rename them for its asset names (`os`, `arch` maps), fix `ext`,
-- and list platforms it has no build for (`unavailable`, "<os>_<arch>").
-- `keep_dir`: install the whole unpacked folder to data/tools/<name> (also on
-- PATH) instead of just the binary to data/bin.
M.tools = {
	{
		name = "lazygit",
		version = "0.67.0",
		url = "https://github.com/jesseduffield/lazygit/releases/download/v{version}/lazygit_{version}_{os}_{arch}.{ext}",
	},
	-- Diagrams (config/diagrams.lua). PlantUML's native build: no Java needed.
	-- (No Intel-Mac build: there, `brew install plantuml` or plantuml.jar + Java.)
	{
		name = "plantuml",
		version = "1.2026.10",
		url = "https://github.com/plantuml/plantuml/releases/download/v{version}/native-plantuml-{os}-{arch}-{version}.{ext}",
		os = { darwin = "macos" },
		arch = { x86_64 = "amd64" },
		ext = "zip",
		unavailable = { "darwin_x86_64" },
		-- Linux/Windows builds load libjava/awt/... from their own folder.
		keep_dir = true,
	},
	-- Mermaid flowcharts and sequence diagrams as text, for terminals without images.
	{
		name = "mermaid-ascii",
		version = "1.6.2",
		url = "https://github.com/AlexanderGrooff/mermaid-ascii/releases/download/{version}/mermaid-ascii_{os}_{arch}.{ext}",
		os = { darwin = "Darwin", linux = "Linux", windows = "Windows" },
	},
}

-- Used until a theme is picked, and if the saved one is unavailable.
M.default_theme = { plugin = "tokyonight.nvim", name = "tokyonight-night" }

-- Tree-sitter parsers. Online: installed by nvim-treesitter (needs the
-- `tree-sitter` CLI and a C compiler). Offline: compiled by scripts/offline.lua
-- with whatever C compiler it finds (cc/gcc/clang/zig/cl). Parsers listed under
-- `requires` in nvim-treesitter (e.g. cpp -> c) are added automatically.
M.parsers = {
	"c", "cpp", "rust", "python", "bash", "powershell", "lua", "luadoc",
	"vim", "vimdoc", "query", "regex", "printf", "comment", "doxygen",
	"markdown", "markdown_inline", "json", "toml", "yaml", "ini",
	-- latex: also how $math$ in Markdown is found for inline rendering
	-- (config/diagrams.lua). Built with `tree-sitter generate`, so offline
	-- boxes need the tree-sitter CLI to compile it (optional).
	"latex",
	"cmake", "make", "ninja", "diff", "gitcommit", "git_rebase", "gitignore",
	"sql", "dockerfile", "hcl",
	"html", "css", "scss", "javascript", "typescript", "tsx", "jsdoc",
	"go", "gomod", "gosum", "gowork", "gotmpl",
}

return M
