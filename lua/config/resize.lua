-- Split sizes that stick.
--
-- Mouse: 'mouse=a' (config/options.lua) lets you drag any status line (resizes
-- the splits above/below it) or vertical separator (left/right). That covers
-- every split, including the build panel, the quickfix list and terminals.
-- This module keeps the sizes you set from being thrown away:
--
--   * Terminal (GUI window) resize scales every split proportionally. It used
--     to run `wincmd =`, which reset every size you had dragged.
--   * Panels remember the size you drag them to and reopen at that size:
--       - build panel (overseer task list): height, and the task list's width
--       - errors pane beside the build output: its share of the panel width
--       - bottom terminals (<C-/>, <leader>t1-3): height
local M = {}

--- Height (fraction of the editor) for new bottom terminals. See config/terminal.lua.
M.term_height = M.term_height or 0.3

local group = vim.api.nvim_create_augroup("config.resize", { clear = true })

local function tiled_wins()
	return vim.tbl_filter(
		function(w) return vim.api.nvim_win_get_config(w).relative == "" end,
		vim.api.nvim_tabpage_list_wins(0)
	)
end

--- Rows/columns available to windows (no command line, tabline).
local function editor_size()
	local tabline = (vim.o.showtabline == 2 or (vim.o.showtabline == 1 and #vim.api.nvim_list_tabpages() > 1)) and 1 or 0
	return vim.o.lines - vim.o.cmdheight - tabline, vim.o.columns
end

---------------------------------------------------------------------------
-- Proportional scaling on terminal resize
---------------------------------------------------------------------------
-- Last known layout of the current tab. Updated after every size change, so
-- when VimResized fires it still holds the sizes from before the resize.
local snap = { rows = 0, cols = 0, wins = {} }

local function take_snapshot()
	snap.rows, snap.cols = editor_size()
	snap.wins = {}
	for _, w in ipairs(tiled_wins()) do
		snap.wins[#snap.wins + 1] = { id = w, h = vim.api.nvim_win_get_height(w), w = vim.api.nvim_win_get_width(w) }
	end
end

local function rescale()
	local rows, cols = editor_size()
	local old = snap
	if old.rows <= 0 or #old.wins < 2 or (old.rows == rows and old.cols == cols) then return end
	local sy, sx = rows / old.rows, cols / old.cols
	-- Twice, like winrestcmd(): setting one window can move its neighbours.
	for _ = 1, 2 do
		for _, s in ipairs(old.wins) do
			if vim.api.nvim_win_is_valid(s.id) then
				pcall(vim.api.nvim_win_set_height, s.id, math.max(1, math.floor(s.h * sy + 0.5)))
				pcall(vim.api.nvim_win_set_width, s.id, math.max(1, math.floor(s.w * sx + 0.5)))
			end
		end
	end
end

vim.api.nvim_create_autocmd("VimResized", {
	group = group,
	desc = "Scale splits proportionally on terminal resize",
	callback = function()
		rescale()
		take_snapshot()
	end,
})
vim.api.nvim_create_autocmd({ "VimEnter", "WinResized", "TabEnter" }, {
	group = group,
	desc = "Remember split sizes for proportional rescaling",
	callback = take_snapshot,
})
take_snapshot()

---------------------------------------------------------------------------
-- Panels remember the size you drag them to
---------------------------------------------------------------------------
local function remember_overseer(win)
	local ok, cfg = pcall(require, "overseer.config")
	if not ok or not cfg.task_list then return end
	-- Measured the way overseer measures when it reopens the panel.
	local okl, layout = pcall(require, "overseer.layout")
	local rows = okl and layout.get_editor_height() or editor_size()
	local tl = cfg.task_list
	-- A fraction (< 1) of the editor height, so it scales with the terminal.
	tl.height = math.min(0.95, (vim.api.nvim_win_get_height(win) + 0.5) / rows) -- +0.5: overseer/snacks round down
	tl.min_height, tl.max_height = 3, 0.95
	tl.width = vim.api.nvim_win_get_width(win)
	tl.min_width, tl.max_width = 10, 0.9
end

local function remember_snacks_term(win, buf)
	if not rawget(_G, "Snacks") then return end
	local ok, terms = pcall(Snacks.terminal.list)
	if not ok then return end
	local rows = vim.o.lines -- what snacks measures a fractional height against
	for _, t in ipairs(terms) do
		if t.buf == buf and t.opts and t.opts.position == "bottom" then
			t.opts.height = math.min(0.95, (vim.api.nvim_win_get_height(win) + 0.5) / rows) -- +0.5: overseer/snacks round down
			M.term_height = t.opts.height -- new bottom terminals open at this height too
		end
	end
end

--- After a mouse drag: store the sizes of the panels that are open now.
function M.remember_panels()
	for _, win in ipairs(tiled_wins()) do
		local buf = vim.api.nvim_win_get_buf(win)
		if vim.bo[buf].filetype == "OverseerList" then
			remember_overseer(win)
		elseif vim.b[buf].snacks_terminal ~= nil then
			remember_snacks_term(win, buf)
		end
	end
	local okp, panel = pcall(require, "config.build_panel")
	if okp then panel.remember_qf_share() end
end

-- Watch for the end of a mouse drag (vim.on_key observes keys without
-- consuming them, so dragging itself is untouched).
local drag, release = vim.keycode("<LeftDrag>"), vim.keycode("<LeftRelease>")
local dragging = false
vim.on_key(function(key)
	if key == drag then
		dragging = true
	elseif key == release and dragging then
		dragging = false
		vim.schedule(M.remember_panels)
	end
end, vim.api.nvim_create_namespace("config.resize"))

return M
