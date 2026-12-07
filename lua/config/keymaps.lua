-- Editor keymaps that don't depend on any plugin. Plugin and LSP keymaps sit
-- next to their config (config/plugins/*.lua, config/lsp.lua).
local map = require("config.util").map

map("n", "<Esc>", "<cmd>nohlsearch<CR>")
map({ "n", "i" }, "<C-s>", "<cmd>write<CR>", "Write buffer")
map({ "n", "i", "v" }, "<Insert>", "<Nop>") -- Insert = Discord push-to-talk
map("n", "<leader>qf", vim.diagnostic.setloclist, "Diagnostics to loclist")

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
