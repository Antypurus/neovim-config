-- The build panel: the bottom dock overseer opens for a task (task list +
-- live output), plus the quickfix list when a task fails.
--
--   Failure with parseable errors -> quickfix opens to the RIGHT of the build
--   output, inside the same bottom panel (not full-width on top of it). Focus
--   stays in your editor. ]q / [q or <CR> in the list jump to the errors.
--   A later successful run closes that side list again.
--
--   <Esc><Esc> (double-tap, from any window) closes the whole panel. The
--   double-tap is detected in config/keymaps.lua. <leader>ot brings it back,
--   <leader>oo opens the last log.
local M = {}

-- Earlier versions mapped <Esc><Esc> per buffer. Drop those on :ConfigReload.
pcall(vim.api.nvim_del_augroup_by_name, "config.build_panel")

local function qf_win()
	local id = vim.fn.getqflist({ winid = 0 }).winid
	return id ~= 0 and id or nil
end

--- The dock's output pane: a window showing a task's output buffer.
local function output_win()
	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
		local buf = vim.api.nvim_win_get_buf(win)
		if vim.b[buf].overseer_task and vim.api.nvim_win_get_config(win).relative == "" then return win end
	end
end

-- Share of the panel width the errors pane takes. Updated when you drag the
-- separator between the output and the errors (config/resize.lua).
M.qf_share = M.qf_share or 0.5

--- After a mouse drag: remember how wide the errors pane is next to the output.
function M.remember_qf_share()
	local qf, out = qf_win(), output_win()
	if not (qf and out and vim.w[qf].cfg_build_qf) then return end
	local qw, ow = vim.api.nvim_win_get_width(qf), vim.api.nvim_win_get_width(out)
	-- Only when they sit side by side (same top row).
	if vim.api.nvim_win_get_position(qf)[1] ~= vim.api.nvim_win_get_position(out)[1] then return end
	M.qf_share = math.min(0.9, math.max(0.1, qw / (qw + ow + 1)))
end

function M.open_qf_beside()
	if qf_win() then vim.cmd("cclose") end
	local out = output_win()
	if out then
		-- Split the output pane: output on the left, errors on the right.
		local total = vim.api.nvim_win_get_width(out)
		vim.api.nvim_win_call(out, function() vim.cmd("vertical rightbelow copen") end)
		local qf = qf_win()
		if qf then
			vim.api.nvim_win_set_width(qf, math.max(20, math.floor(total * M.qf_share)))
			vim.w[qf].cfg_build_qf = true
		end
	else
		-- Panel closed: a short list at the bottom, without taking focus.
		local cur = vim.api.nvim_get_current_win()
		vim.cmd("botright 10copen")
		local qf = qf_win()
		if qf then vim.w[qf].cfg_build_qf = true end
		if vim.api.nvim_win_is_valid(cur) then vim.api.nvim_set_current_win(cur) end
	end
end

--- Close the error list only if the build panel opened it.
function M.close_qf()
	local qf = qf_win()
	if qf and vim.w[qf].cfg_build_qf then vim.cmd("cclose") end
end

--- <leader>qf: toggle the quickfix list. Opens beside the build output when the
--- build panel is open, else at the bottom, and moves the cursor into it.
function M.toggle_qf()
	if qf_win() then
		vim.cmd("cclose")
		return
	end
	if #vim.fn.getqflist() == 0 then
		vim.notify("Quickfix list is empty", vim.log.levels.INFO)
		return
	end
	if output_win() then
		M.open_qf_beside()
	else
		vim.cmd("botright 10copen")
	end
	local qf = qf_win()
	if qf then vim.api.nvim_set_current_win(qf) end
end

--- <Esc><Esc>: close everything that belongs to the build panel.
--- A quickfix list from something else (e.g. grep) is left alone, unless
--- you're in it.
function M.close()
	local qf = qf_win()
	if qf and (vim.w[qf].cfg_build_qf or vim.api.nvim_get_current_win() == qf) then vim.cmd("cclose") end
	local ok, window = pcall(require, "overseer.window")
	if ok then window.close() end
	-- An output pane left open on its own (e.g. opened with `o` from the list).
	local out = output_win()
	if out and #vim.api.nvim_tabpage_list_wins(0) > 1 then pcall(vim.api.nvim_win_close, out, false) end
end

return M
