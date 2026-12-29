-- Full diagnostics for the cursor line, wrapped to the window, shown below it.
--
-- Virtual text at the end of a line can't wrap: long messages are cut off at
-- the window edge. So rest the cursor on the line ('updatetime') and its
-- messages appear underneath in full; other lines keep the short version.
-- (Neovim's own `virtual_lines` indents messages to the error's column, which
-- leaves no room when the error is far to the right.)
-- Very long messages are capped at half the window: <C-w>d opens everything.
local M = {}

local ns = vim.api.nvim_create_namespace("config.diagnostic_lines")
local group = vim.api.nvim_create_augroup("config.diagnostic_lines", { clear = true })
local shown ---@type { buf: integer, lnum: integer }?

local hl = {
	[vim.diagnostic.severity.ERROR] = "DiagnosticVirtualLinesError",
	[vim.diagnostic.severity.WARN] = "DiagnosticVirtualLinesWarn",
	[vim.diagnostic.severity.INFO] = "DiagnosticVirtualLinesInfo",
	[vim.diagnostic.severity.HINT] = "DiagnosticVirtualLinesHint",
}

--- Wrap at word boundaries, keeping line breaks and indentation. Words longer
--- than a whole line are split.
local function wrap(text, width)
	local out = {}
	for line in vim.gsplit(text:gsub("\r", ""):gsub("\t", "    "), "\n") do
		local cur, empty = line:match("^%s*"), true
		if #cur > width / 2 then cur = "" end
		for word in line:gmatch("%S+") do
			local sep = empty and "" or " "
			if not empty and vim.fn.strdisplaywidth(cur .. sep .. word) > width then
				out[#out + 1] = cur
				cur, sep = "", ""
			end
			cur, empty = cur .. sep .. word, false
			while vim.fn.strdisplaywidth(cur) > width do
				local n = vim.fn.strchars(cur)
				while n > 1 and vim.fn.strdisplaywidth(vim.fn.strcharpart(cur, 0, n)) > width do
					n = n - 1
				end
				out[#out + 1] = vim.fn.strcharpart(cur, 0, n)
				cur = vim.fn.strcharpart(cur, n)
				if n <= 1 then break end
			end
		end
		if not empty then out[#out + 1] = cur end
	end
	return out
end

function M.clear()
	if shown and vim.api.nvim_buf_is_valid(shown.buf) then vim.api.nvim_buf_clear_namespace(shown.buf, ns, 0, -1) end
	shown = nil
end

function M.show()
	M.clear()
	local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
	if vim.api.nvim_get_mode().mode ~= "n" or not vim.diagnostic.is_enabled({ bufnr = buf }) then return end
	local lnum = vim.api.nvim_win_get_cursor(win)[1] - 1
	local diags = vim.diagnostic.get(buf, { lnum = lnum })
	if #diags == 0 then return end
	table.sort(diags, function(a, b)
		if a.severity ~= b.severity then return a.severity < b.severity end
		return a.col < b.col
	end)

	-- Align with the code, unless that would squeeze the text.
	local total = vim.api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
	local indent = math.min(vim.fn.indent(lnum + 1), math.floor(total / 3))
	local width = math.max(10, total - indent - 3)
	local pad = (" "):rep(indent)

	local lines = {}
	for _, d in ipairs(diags) do
		local origin = table.concat(vim.tbl_map(tostring, { d.source or "", d.code or "" }), " "):gsub("^%s+", ""):gsub("%s+$", "")
		local text = d.message .. (origin ~= "" and (" [" .. origin .. "]") or "")
		for i, l in ipairs(wrap(text, width)) do
			lines[#lines + 1] = { { pad }, { (i == 1 and "■ " or "  ") .. l, hl[d.severity] } }
		end
	end
	local height = vim.api.nvim_win_get_height(win)
	local max = math.max(3, math.floor(height / 2))
	if #lines > max then
		lines = vim.list_slice(lines, 1, max - 1)
		lines[max] = { { pad }, { "  … <C-w>d shows everything", "Comment" } }
	end

	-- At the bottom of the window there is no room below: put them above.
	local line_rows = vim.api.nvim_win_text_height(win, { start_row = lnum, end_row = lnum }).all
	local top = vim.api.nvim_win_call(win, function() return vim.fn.winline() end)
	vim.api.nvim_buf_set_extmark(buf, ns, lnum, 0, {
		virt_lines = lines,
		virt_lines_above = height - (top + line_rows - 1) < #lines and top > #lines,
	})
	shown = { buf = buf, lnum = lnum }
end

vim.api.nvim_create_autocmd("CursorHold", {
	group = group,
	desc = "Show the cursor line's diagnostics in full",
	callback = function()
		-- Already up for this line: redrawing would only flicker.
		local lnum = vim.api.nvim_win_get_cursor(0)[1] - 1
		if not (shown and shown.buf == vim.api.nvim_get_current_buf() and shown.lnum == lnum) then M.show() end
	end,
})
vim.api.nvim_create_autocmd("CursorMoved", {
	group = group,
	callback = function()
		if shown and shown.lnum ~= vim.api.nvim_win_get_cursor(0)[1] - 1 then M.clear() end
	end,
})
vim.api.nvim_create_autocmd({ "InsertEnter", "WinLeave", "BufLeave" }, { group = group, callback = M.clear })
-- Refresh what's on screen when it changes underneath (fixed, or new width).
vim.api.nvim_create_autocmd({ "DiagnosticChanged", "WinResized" }, {
	group = group,
	callback = function()
		if shown then vim.schedule(function()
			if shown and shown.buf == vim.api.nvim_get_current_buf() then M.show() end
		end) end
	end,
})

return M
