-- mini.nvim covers: icons, statusline, key hints, surround, better textobjects
-- and TODO/FIXME highlighting. Every mini module can safely be set up again,
-- so :ConfigReload simply re-runs this file.
if not require("config.pack").has("mini.nvim") then return end

local nerd = vim.g.have_nerd_font

require("mini.icons").setup({ style = nerd and "glyph" or "ascii" })
MiniIcons.mock_nvim_web_devicons() -- for plugins that expect nvim-web-devicons

local statusline = require("mini.statusline")
statusline.setup({
	use_icons = nerd,
	content = {
		-- mini's default layout + time tracked today (when wakatime is on).
		active = function()
			local S = MiniStatusline
			local mode, mode_hl = S.section_mode({ trunc_width = 120 })
			local git = S.section_git({ trunc_width = 40 })
			local diff = S.section_diff({ trunc_width = 75 })
			local diagnostics = S.section_diagnostics({ trunc_width = 75 })
			local lsp = S.section_lsp({ trunc_width = 75 })
			local filename = S.section_filename({ trunc_width = 140 })
			local fileinfo = S.section_fileinfo({ trunc_width = 120 })
			local location = S.section_location({ trunc_width = 75 })
			local search = S.section_searchcount({ trunc_width = 75 })
			local wt = _G.__cfg_wakatime_status
			local time = (wt and not S.is_truncated(110)) and wt() or ""
			return S.combine_groups({
				{ hl = mode_hl, strings = { mode } },
				{ hl = "MiniStatuslineDevinfo", strings = { git, diff, diagnostics, lsp } },
				"%<",
				{ hl = "MiniStatuslineFilename", strings = { filename } },
				"%=",
				{ hl = "MiniStatuslineFileinfo", strings = { time, fileinfo } },
				{ hl = mode_hl, strings = { search, location } },
			})
		end,
	},
})
---@diagnostic disable-next-line: duplicate-set-field
statusline.section_location = function() return "%2l:%-2v" end

-- Key hints (which-key style). Popup shows after `delay` ms of hesitation.
local clue = require("mini.clue")
clue.setup({
	triggers = {
		{ mode = "n", keys = "<Leader>" },
		{ mode = "x", keys = "<Leader>" },
		{ mode = "n", keys = "g" },
		{ mode = "x", keys = "g" },
		{ mode = "n", keys = "z" },
		{ mode = "n", keys = "<C-w>" },
		{ mode = "n", keys = "[" },
		{ mode = "n", keys = "]" },
		{ mode = "n", keys = "'" },
		{ mode = "n", keys = "`" },
		{ mode = "n", keys = '"' },
		{ mode = "x", keys = '"' },
		{ mode = "i", keys = "<C-r>" },
		{ mode = "i", keys = "<C-x>" },
	},
	clues = {
		{ mode = "n", keys = "<Leader>s", desc = "+Search" },
		{ mode = "n", keys = "<Leader>c", desc = "+Code" },
		{ mode = "n", keys = "<Leader>q", desc = "+Quickfix/lists" },
		{ mode = "n", keys = "<Leader>d", desc = "+Debug" },
		{ mode = "n", keys = "<Leader>g", desc = "+Git" },
		{ mode = "n", keys = "<Leader>r", desc = "+Reload" },
		{ mode = "n", keys = "<Leader>t", desc = "+Toggle/terminal" },
		{ mode = "n", keys = "<Leader>o", desc = "+Tasks/output" },
		{ mode = "n", keys = "gr", desc = "+LSP" },
		clue.gen_clues.builtin_completion(),
		clue.gen_clues.g(),
		clue.gen_clues.marks(),
		clue.gen_clues.registers(),
		clue.gen_clues.windows(),
		clue.gen_clues.z(),
	},
	window = { delay = 300 },
})

-- Textobjects: a/i + ( [ { ' " ` q(uote) b(racket) a(rgument) f(unction call)...
-- plus tree-sitter based F(unction definition) and c(lass).
local ai = require("mini.ai")
local ts_spec = ai.gen_spec.treesitter
ai.setup({
	n_lines = 500,
	custom_textobjects = {
		F = ts_spec({ a = "@function.outer", i = "@function.inner" }),
		c = ts_spec({ a = "@class.outer", i = "@class.inner" }),
		o = ts_spec({ a = { "@conditional.outer", "@loop.outer" }, i = { "@conditional.inner", "@loop.inner" } }),
	},
})

require("mini.surround").setup() -- sa{motion}{char} add, sd{char} delete, sr{old}{new} replace

-- TODO/FIXME/... highlighting. Keywords shared with the TODO search (config/todo.lua).
require("mini.hipatterns").setup({ highlighters = require("config.todo").highlighters() })
