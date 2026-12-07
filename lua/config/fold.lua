-- Function folding on demand.
--   <A-->  collapse the function around the cursor. Pressed again on a
--          collapsed function, collapses the next enclosing one (method ->
--          class -> namespace...).
--   <A-+>  expand the collapsed function under the cursor (<A-=> works too,
--          the same key without Shift).
--
-- Folds are manual and created only on keypress from tree-sitter's
-- @function.outer (nvim-treesitter-textobjects queries). Nothing is computed
-- while typing, unlike foldmethod=expr. Without a parser, <A--> falls back to
-- closing the fold under the cursor.
local map = require("config.util").map

local M = {}

-- Show the folded line itself (syntax-highlighted) instead of "+-- 12 lines".
vim.o.foldtext = ""
vim.opt.fillchars:append({ fold = " " })
vim.o.foldmethod = "manual"

--- Function ranges (0-based rows) that contain `row`, innermost first.
local function functions_at(buf, row)
	local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
	if not ok or not parser then return nil end
	local tree = parser:parse({ row, row + 1 })[1]
	local lang = parser:lang()
	local query = vim.treesitter.query.get(lang, "textobjects")
	if not query then return nil end

	local ranges = {}
	-- Restricting to [row, row+1) only visits nodes overlapping the cursor line,
	-- so the cost doesn't grow with file size.
	for id, node in query:iter_captures(tree:root(), buf, row, row + 1) do
		if query.captures[id] == "function.outer" then
			local srow, _, erow, ecol = node:range()
			if ecol == 0 and erow > srow then erow = erow - 1 end -- range ends at col 0 of the next line
			if srow <= row and row <= erow and erow > srow then ranges[#ranges + 1] = { srow, erow } end
		end
	end
	-- Innermost first: smallest span first.
	table.sort(ranges, function(a, b) return (a[2] - a[1]) < (b[2] - b[1]) end)
	return ranges
end

function M.collapse()
	local row = vim.api.nvim_win_get_cursor(0)[1] - 1
	local ranges = functions_at(0, row)
	if not ranges then
		pcall(vim.cmd, "normal! zc")
		return
	end
	for _, r in ipairs(ranges) do
		local s, e = r[1] + 1, r[2] + 1 -- 1-based lines
		-- Skip functions already collapsed (exactly this range), so repeating moves outward.
		if not (vim.fn.foldclosed(s) == s and vim.fn.foldclosedend(s) == e) then
			vim.cmd(("%d,%dfold"):format(s, e)) -- creates the fold closed
			vim.api.nvim_win_set_cursor(0, { s, 0 })
			return
		end
	end
	vim.notify("No enclosing function", vim.log.levels.INFO)
end

function M.expand()
	local line = vim.fn.line(".")
	if vim.fn.foldclosed(line) == -1 then return end
	-- Delete the fold rather than only opening it, so collapsing again later
	-- doesn't stack duplicate folds. Nested folds inside are kept.
	vim.cmd("normal! zd")
	-- A fold that was nested inside may now be closed at the cursor. Open it too.
	while vim.fn.foldclosed(line) ~= -1 do
		vim.cmd("normal! zo")
	end
end

map("n", "<A-->", M.collapse, "Collapse function")
map("n", "<A-+>", M.expand, "Expand function")
map("n", "<A-=>", M.expand, "Expand function")

return M
