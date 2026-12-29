-- snacks.nvim: picker, file explorer, notifications, big-file guard, LSP
-- reference highlighting. setup() itself is cheap: every module loads on its
-- first event or call.
--
-- Picker options are passed per call (not to setup), so :ConfigReload picks
-- up changes. snacks' own setup() can only run once per session.
if not require("config.pack").has("snacks.nvim") then return end

local map = require("config.util").map

if not package.loaded["snacks"] or not require("snacks").did_setup then
	require("snacks").setup({
		bigfile = { size = 1024 * 1024 }, -- >1MB: no treesitter/LSP/syntax extras
		-- quickfile is left off on purpose: it starts tree-sitter synchronously
		-- and blocks the first frame (~120 ms for C++). config/plugins/treesitter.lua defers that.
		notifier = { timeout = 3000 },
		input = {},
		picker = { ui_select = true },
		explorer = { replace_netrw = true },
		words = { debounce = 150 }, -- highlight references under cursor, ]] / [[ to jump
		-- Images, diagrams and math drawn in the terminal (config/diagrams.lua).
		image = require("config.diagrams").snacks_image(),
	})
end

-- LSP progress through the notifier (replaces fidget.nvim).
vim.api.nvim_create_autocmd("LspProgress", {
	group = vim.api.nvim_create_augroup("config.lsp.progress", { clear = true }),
	callback = function(ev)
		local value = ev.data.params.value
		vim.notify(vim.lsp.status(), vim.log.levels.INFO, {
			id = "lsp_progress",
			title = "LSP",
			opts = function(n) n.icon = value.kind == "end" and " " or "󰔟 " end,
		})
	end,
})

---------------------------------------------------------------------------
-- Picker
---------------------------------------------------------------------------
local exclude = { "build", "ThirdParty", ".cache", "target", "__pycache__", ".venv", "node_modules" }

-- <A-e> inside these pickers filters by file type (config/extfilter.lua).
local extfilter = require("config.extfilter")
local filterable = { files = true, grep = true, grep_word = true }
local function P(source, opts)
	return function() Snacks.picker[source](filterable[source] and extfilter.with(opts) or opts) end
end

local files = { hidden = true, exclude = exclude }
local grep = { hidden = true, exclude = exclude }

map("n", "<leader><leader>", P("smart", { multi = { "buffers", "recent", { source = "files", hidden = true, exclude = exclude } } }), "Smart find (buffers/recent/files)")
map("n", "<leader>sf", P("files", files), "Files")
-- Centered modal file picker. Preview hidden, <A-p> toggles it.
-- NOTE: replaces <C-o> (jumplist back). <C-i> still jumps forward, in
-- terminals that can tell it from <Tab> (config/keymaps.lua).
map("n", "<C-o>", P("files", vim.tbl_extend("force", files, { layout = { preset = "select" } })), "Find files (modal)")
map("n", "<leader>sg", P("grep", grep), "Live grep")

-- <C-f>: fuzzy search lines in the current file (results preview in place).
-- <C-S-f>: live grep across the whole repo (git root, not just cwd). In
-- visual mode it greps the selection. Needs a terminal that reports
-- Ctrl+Shift chords: kitty, Ghostty, WezTerm, foot, Windows Terminal,
-- iTerm2 (with "report keys using CSI u"). Fallback: <leader>sg.
local function repo_root() return Snacks.git.get_root() or vim.fn.getcwd() end
map("n", "<C-f>", P("lines"), "Search in file")
-- Repo search: <Tab> inside the picker swaps exact/regex <-> fuzzy (config/search.lua).
map("n", "<C-S-f>", function() require("config.search").grep(vim.tbl_extend("force", grep, { cwd = repo_root() })) end, "Search in repo")
map("x", "<C-S-f>", function() Snacks.picker.grep_word(extfilter.with(vim.tbl_extend("force", grep, { cwd = repo_root() }))) end, "Search selection in repo")
map({ "n", "x" }, "<leader>sw", P("grep_word", grep), "Grep word/selection")
map("n", "<leader>s/", P("lines"), "Lines in buffer")
map("n", "<leader>sb", P("buffers"), "Buffers")
map("n", "<leader>s.", P("recent"), "Recent files")
map("n", "<leader>sh", P("help"), "Help")
map("n", "<leader>sk", P("keymaps"), "Keymaps")
map("n", "<leader>sc", P("commands"), "Commands")
map("n", "<leader>sd", P("diagnostics_buffer"), "Diagnostics (buffer)")
map("n", "<leader>sD", P("diagnostics"), "Diagnostics (workspace)")
map("n", "<leader>ss", P("lsp_symbols"), "Document symbols")
map("n", "<leader>sS", P("lsp_workspace_symbols"), "Workspace symbols")
map("n", "<leader>sq", P("qflist"), "Quickfix list")
map("n", "<leader>su", P("undo"), "Undo tree")
map("n", "<leader>sr", P("resume"), "Resume last picker")
map("n", "<leader>gS", P("git_status"), "Git status")
map("n", "<leader>gl", P("git_log_file"), "Git log (file)")
map("n", "<leader>n", function() Snacks.notifier.show_history() end, "Notification history")

-- File tree (floating panel on the right, over the splits). Shows dotfiles
-- and gitignored files.
--   <C-n>      toggle the tree
--   <F1>       focus the tree and reveal the current file (opens it if closed)
--   <leader>e  same as <C-n>
--   <C-S-f>    (in the tree) search only inside the hovered folder, or the
--              hovered file's folder. Same search as the repo-wide <C-S-f>.
local tree_w = 40
local tree_opts = {
	hidden = true,
	ignored = true,
	exclude = { ".git" },
	-- A floating panel docked to the right edge, on a layer above the splits:
	-- opening/closing it never resizes them (snacks' "sidebar" preset is a
	-- real split and takes width from your windows). Not reachable with
	-- <C-w>h/l (floats aren't): use <F1>, or click it.
	layout = {
		preview = false,
		layout = {
			position = "float",
			relative = "editor",
			backdrop = false,
			width = tree_w,
			min_width = tree_w,
			-- Full height, except the command line.
			height = function() return vim.o.lines - vim.o.cmdheight end,
			row = 0,
			col = function() return vim.o.columns - tree_w end,
			border = "left", -- a │ separating it from the code underneath
			box = "vertical",
			{ win = "input", height = 1, border = true, title = "{title} {live} {flags}", title_pos = "center" },
			{ win = "list", border = "none" },
		},
	},
	actions = {
		grep_in_dir = function(picker)
			local dir = picker:dir()
			require("config.search").grep(vim.tbl_extend("force", grep, {
				cwd = dir,
				title = "Search in " .. vim.fn.fnamemodify(dir, ":~:."),
			}))
		end,
	},
	-- <C-n> closes the tree from inside it too (the picker's default <C-n> is "move down").
	win = {
		list = { keys = { ["<C-S-f>"] = "grep_in_dir", ["<C-n>"] = "close" } },
		input = { keys = { ["<C-n>"] = { "close", mode = { "n", "i" } } } },
	},
}
local function tree() return Snacks.picker.get({ source = "explorer" })[1] end

local function tree_toggle()
	local t = tree()
	if t then
		t:close()
	else
		Snacks.explorer.open(tree_opts)
	end
end

local function tree_reveal()
	local t = tree()
	if not t then
		Snacks.explorer.open(vim.tbl_extend("force", tree_opts, { on_show = function() Snacks.explorer.reveal() end }))
	else
		Snacks.explorer.reveal()
		t:focus("list")
	end
end

map("n", "<C-n>", tree_toggle, "File tree (toggle)")
map("n", "<F1>", tree_reveal, "File tree: reveal current file")
map("n", "<leader>e", tree_toggle, "File tree (toggle)")

---------------------------------------------------------------------------
-- LSP pickers (used by config/lsp.lua on attach)
---------------------------------------------------------------------------
_G.__cfg_lsp_pickers = {
	definition = P("lsp_definitions"),
	declaration = P("lsp_declarations"),
	references = P("lsp_references"),
	implementation = P("lsp_implementations"),
	type_definition = P("lsp_type_definitions"),
	incoming_calls = P("lsp_incoming_calls"),
	outgoing_calls = P("lsp_outgoing_calls"),
}
