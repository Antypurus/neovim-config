-- Git, in layers:
--   gitsigns    hunks in the gutter: stage/reset/preview/blame per hunk (in-buffer)
--   lazygit     full git client in a float: commit, stage, branches, rebase,
--               stash, conflicts, push/pull. Uses the Neovim theme, and "edit file"
--               opens in this Neovim. Through snacks (no extra plugin). The
--               lazygit binary comes from the system or, offline, from
--               scripts/offline.lua (tools).
--   pickers     <leader>gS status, <leader>gl file log (config/plugins/snacks.lua)
--
--   <leader>gg  lazygit (repo of the current file)
--   <leader>gf  lazygit: history of the current file
--   <leader>gL  lazygit: repo log
--   <leader>go  open the current file/line on the remote (GitHub/GitLab/...)
local pack = require("config.pack")
local map = require("config.util").map

if pack.has("snacks.nvim") then
	local function lazygit(fn)
		return function()
			if vim.fn.executable("lazygit") == 0 then
				vim.notify(
					"lazygit not found.\nOnline: brew/apt/winget/scoop install lazygit\n"
						.. "Offline: it's in the offline downloads (nvim -l scripts/offline.lua urls)",
					vim.log.levels.WARN
				)
				return
			end
			local root = Snacks.git.get_root() or vim.fn.getcwd()
			fn({ cwd = root })
		end
	end
	map("n", "<leader>gg", lazygit(function(o) Snacks.lazygit(o) end), "Lazygit")
	map("n", "<leader>gf", lazygit(function(o) Snacks.lazygit.log_file(o) end), "Lazygit: file history")
	map("n", "<leader>gL", lazygit(function(o) Snacks.lazygit.log(o) end), "Lazygit: repo log")
	map({ "n", "x" }, "<leader>go", function() Snacks.gitbrowse() end, "Open on remote")
end

if not pack.has("gitsigns.nvim") then return end

local opts = {
	signs = {
		add = { text = "+" },
		change = { text = "~" },
		delete = { text = "_" },
		topdelete = { text = "‾" },
		changedelete = { text = "~" },
	},
	-- Diff work happens in a worker off the main loop. Keep updates debounced.
	update_debounce = 150,
	max_file_length = 20000,
	on_attach = function(buf)
		local gs = require("gitsigns")
		local m = function(mode, lhs, rhs, desc) vim.keymap.set(mode, lhs, rhs, { buffer = buf, desc = desc }) end
		m("n", "]h", function() gs.nav_hunk("next") end, "Next hunk")
		m("n", "[h", function() gs.nav_hunk("prev") end, "Prev hunk")
		m("n", "<leader>gs", gs.stage_hunk, "Stage hunk")
		m("n", "<leader>gr", gs.reset_hunk, "Reset hunk")
		m("x", "<leader>gs", function() gs.stage_hunk({ vim.fn.line("."), vim.fn.line("v") }) end, "Stage lines")
		m("x", "<leader>gr", function() gs.reset_hunk({ vim.fn.line("."), vim.fn.line("v") }) end, "Reset lines")
		m("n", "<leader>gp", gs.preview_hunk_inline, "Preview hunk")
		m("n", "<leader>gb", gs.blame_line, "Blame line")
		m("n", "<leader>gB", gs.blame, "Blame buffer")
		m("n", "<leader>gd", gs.diffthis, "Diff against index")
		m({ "o", "x" }, "ih", gs.select_hunk, "Hunk")
	end,
}

require("config.util").lazy("gitsigns", { "BufReadPre", "BufNewFile" }, function() require("gitsigns").setup(opts) end)
