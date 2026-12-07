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
-- {os} = linux|darwin|windows, {arch} = x86_64|arm64, {ext} = tar.gz|zip
M.tools = {
	{
		name = "lazygit",
		version = "0.67.0",
		url = "https://github.com/jesseduffield/lazygit/releases/download/v{version}/lazygit_{version}_{os}_{arch}.{ext}",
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
	"cmake", "make", "ninja", "diff", "gitcommit", "git_rebase", "gitignore",
	"sql", "dockerfile", "hcl",
	"html", "css", "scss", "javascript", "typescript", "tsx", "jsdoc",
	"go", "gomod", "gosum", "gowork", "gotmpl",
}

return M
