-- Editor keymaps that don't depend on any plugin. Plugin and LSP keymaps sit
-- next to their config (config/plugins/*.lua, config/lsp.lua).
local map = require("config.util").map

-- <Esc>: clear search highlight, instantly. A second <Esc> within 400 ms
-- (a double-tap) also closes the build panel, the debug panel/output, the
-- diagram preview and lazygit, from any window (config/build_panel.lua, config/plugins/debug.lua,
-- config/terminal.lua). This is a timer, not an <Esc><Esc> mapping, so a
-- single <Esc> never waits for 'timeoutlen'.
local last_esc = 0
map("n", "<Esc>", function()
	vim.cmd("nohlsearch")
	local now = vim.uv.now()
	if now - last_esc < 400 then
		last_esc = 0
		local ok, panel = pcall(require, "config.build_panel")
		if ok then panel.close() end
		local ok_dbg, dbg = pcall(require, "config.plugins.debug")
		if ok_dbg and type(dbg) == "table" then dbg.close_output() end
		if _G.__cfg_close_lazygit then _G.__cfg_close_lazygit() end
		local ok_dia, dia = pcall(require, "config.diagrams")
		if ok_dia then dia.close() end
	else
		last_esc = now
	end
end, "Clear highlight (double-tap: close build/debug panels, lazygit)")
map({ "n", "i" }, "<C-s>", "<cmd>write<CR>", "Write buffer")
map({ "n", "i", "v" }, "<Insert>", "<Nop>") -- Insert = Discord push-to-talk
map("n", "<leader>ql", vim.diagnostic.setloclist, "Diagnostics to loclist")
-- Quickfix toggle: beside the build output when the build panel is open.
map("n", "<leader>qf", function() require("config.build_panel").toggle_qf() end, "Toggle quickfix list")

-- With wrapping on, j/k move by screen line. With a count (5j) they still
-- move by real line, so relative jumps keep working.
map({ "n", "x" }, "j", "v:count == 0 ? 'gj' : 'j'", nil, { expr = true })
map({ "n", "x" }, "k", "v:count == 0 ? 'gk' : 'k'", nil, { expr = true })
map({ "n", "x" }, "<Down>", "v:count == 0 ? 'gj' : 'j'", nil, { expr = true })
map({ "n", "x" }, "<Up>", "v:count == 0 ? 'gk' : 'k'", nil, { expr = true })

-- Splits
map("n", "<leader>vs", "<cmd>vsplit<CR>", "Vertical split")
map("n", "<leader>hs", "<cmd>split<CR>", "Horizontal split")
map("n", "<leader>cc", "<cmd>close<CR>", "Close window")
map("n", "<S-Left><S-Left>", "<C-w>h", "Window left")
map("n", "<S-Right><S-Right>", "<C-w>l", "Window right")
map("n", "<S-Up><S-Up>", "<C-w>k", "Window up")
map("n", "<S-Down><S-Down>", "<C-w>j", "Window down")

-- Move lines/blocks (uses :move so registers stay untouched)
map("n", "<A-Up>", "<cmd>move .-2<CR>==", "Move line up")
map("n", "<A-Down>", "<cmd>move .+1<CR>==", "Move line down")
map("v", "<A-Up>", ":move '<-2<CR>gv=gv", "Move block up")
map("v", "<A-Down>", ":move '>+1<CR>gv=gv", "Move block down")

-- Tab / Shift-Tab indent and unindent the line or the selection (which stays
-- selected, so it can be repeated). Counts work: 3<Tab> indents 3 lines.
-- "x", not "v": in select mode Tab jumps between snippet placeholders.
map("n", "<Tab>", ">>", "Indent line")
map("n", "<S-Tab>", "<<", "Unindent line")
map("x", "<Tab>", ">gv", "Indent selection")
map("x", "<S-Tab>", "<gv", "Unindent selection")
-- Keep <C-i> (jumplist forward) separate, for terminals that can tell it from
-- <Tab> (Ghostty, kitty, WezTerm...). In others the two are the same key: Tab wins.
map("n", "<C-i>", "<C-i>", "Jump forward")

-- Smart home
map("n", "<Home>", "^")
map("i", "<Home>", "<C-o>^")

-- Delete the previous word, treating anything non-alphanumeric as a separator.
map("i", "<A-BS>", function()
	local row, col = unpack(vim.api.nvim_win_get_cursor(0))
	if col == 0 then return end
	local line = vim.api.nvim_get_current_line()
	local pos = col
	while pos > 0 and not line:sub(pos, pos):match("%w") do
		pos = pos - 1
	end
	while pos > 0 and line:sub(pos, pos):match("%w") do
		pos = pos - 1
	end
	vim.api.nvim_buf_set_text(0, row - 1, pos, row - 1, col, {})
	vim.api.nvim_win_set_cursor(0, { row, pos })
end, "Delete previous word")
