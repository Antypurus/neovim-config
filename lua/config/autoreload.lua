-- Reload buffers when their file changes on disk (another editor, git, a
-- formatter, an AI agent...), consistently and without prompts.
--
-- Neovim's 'autoread' only checks files when something triggers a check: the
-- terminal reporting focus, a :! command, :checktime. Editing a file from
-- another pane while Neovim keeps focus triggers none of these, so changes
-- showed up late or not at all. Here:
--
--   * Every file buffer is watched (libuv fs_event: inotify / FSEvents), so a
--     change is picked up within ~100 ms, even while Neovim is idle or unfocused.
--     Atomic saves (write temp file + rename) are handled: the watch is re-armed.
--   * Fallback checks on focus, entering a buffer/window, leaving a terminal
--     (lazygit) and CursorHold. They cover what a watch can miss, e.g. a file
--     changed by another machine on a network filesystem (NFS).
--   * No prompts. Unmodified buffer -> reloaded, with a notification.
--     Buffer with unsaved changes -> left alone, with a warning:
--     :e! loads the disk version, :w overwrites it with yours.
--     File deleted -> warning, the buffer keeps your text.
local M = {}

local group = vim.api.nvim_create_augroup("config.autoreload", { clear = true })
vim.o.autoread = true

-- Watchers survive :ConfigReload in this global: stop the old ones first.
_G.__cfg_autoreload = _G.__cfg_autoreload or {}
local watchers = _G.__cfg_autoreload ---@type table<integer, uv.uv_fs_event_t>
for buf, w in pairs(watchers) do
	pcall(function() w:stop() w:close() end)
	watchers[buf] = nil
end

--- :checktime can't run in the command-line window or while typing a command.
local function can_check() return vim.fn.getcmdwintype() == "" and not vim.api.nvim_get_mode().mode:match("^[cr]") end

local function checktime(buf)
	if not can_check() then return end
	if buf then
		if vim.api.nvim_buf_is_valid(buf) then pcall(vim.cmd.checktime, buf) end
	else
		pcall(vim.cmd.checktime)
	end
end

local function is_file_buf(buf)
	return vim.api.nvim_buf_is_valid(buf)
		and vim.bo[buf].buftype == ""
		and vim.api.nvim_buf_get_name(buf) ~= ""
		and vim.api.nvim_buf_is_loaded(buf)
end

local function unwatch(buf)
	local w = watchers[buf]
	if w then
		watchers[buf] = nil
		pcall(function() w:stop() w:close() end)
	end
end

local watch
--- Watch this buffer's file. On any event: debounce, re-arm (an atomic save
--- replaces the file, and the old watch would go quiet), then check it.
watch = function(buf)
	unwatch(buf)
	if not is_file_buf(buf) then return end
	local path = vim.api.nvim_buf_get_name(buf)
	if not vim.uv.fs_stat(path) then return end
	local w = vim.uv.new_fs_event()
	if not w then return end
	local pending = false
	local ok = w:start(path, {}, function(err)
		if err or pending then return end
		pending = true
		vim.defer_fn(function()
			pending = false
			if watchers[buf] ~= w then return end -- replaced or detached meanwhile
			watch(buf)
			checktime(buf)
		end, 100)
	end)
	if ok then
		watchers[buf] = w
	else
		pcall(function() w:close() end)
	end
end

vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost", "BufFilePost" }, {
	group = group,
	desc = "Watch the file for outside changes",
	callback = function(ev) watch(ev.buf) end,
})
vim.api.nvim_create_autocmd({ "BufUnload", "BufDelete", "BufWipeout" }, {
	group = group,
	desc = "Stop watching the file",
	callback = function(ev) unwatch(ev.buf) end,
})
vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "WinEnter", "TermLeave", "TermClose", "CursorHold", "CursorHoldI" }, {
	group = group,
	desc = "Check open files for outside changes",
	callback = function() checktime() end,
})

-- Decide what happens to a changed file ourselves (defining this autocmd
-- replaces Neovim's built-in prompts). Each warning is shown once per change:
-- a deleted file or a conflict would otherwise be reported on every check.
local handled = {} ---@type table<integer, true> buffers FileChangedShell kept as they are

--- Warn about this buffer once per state (key), until it changes again.
local function warn_once(buf, key, msg)
	if vim.b[buf].cfg_autoreload_warned == key then return end
	vim.b[buf].cfg_autoreload_warned = key
	vim.notify(msg, vim.log.levels.WARN)
end

vim.api.nvim_create_autocmd("FileChangedShell", {
	group = group,
	desc = "Reload changed files without prompting",
	callback = function(ev)
		local buf = ev.buf
		local name = vim.fn.fnamemodify(ev.file, ":~:.")
		local reason = vim.v.fcs_reason
		vim.v.fcs_choice = ""
		if reason == "deleted" then
			warn_once(buf, "deleted", name .. " was deleted on disk. The buffer keeps your text (:w writes it back).")
		elseif reason == "conflict" or (reason == "changed" and vim.bo[buf].modified) then
			local st = vim.uv.fs_stat(ev.file)
			warn_once(
				buf,
				"conflict:" .. (st and (st.mtime.sec .. "." .. st.mtime.nsec .. ":" .. st.size) or ""),
				name .. " changed on disk, but you have unsaved changes here.\n:e! loads the disk version, :w overwrites it with yours."
			)
		elseif reason == "changed" then
			-- Not reached while 'autoread' is on: Neovim reloads unmodified buffers
			-- itself, firing only FileChangedShellPost.
			vim.v.fcs_choice = "reload"
			return
		end
		-- Warned (or "mode"/"time": permissions or timestamp only): no reload.
		handled[buf] = true
	end,
})
vim.api.nvim_create_autocmd("FileChangedShellPost", {
	group = group,
	desc = "Say which file was reloaded",
	callback = function(ev)
		if handled[ev.buf] then
			handled[ev.buf] = nil
			return
		end
		vim.notify("Reloaded " .. vim.fn.fnamemodify(ev.file, ":~:.") .. " (changed on disk)", vim.log.levels.INFO)
	end,
})
vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost" }, {
	group = group,
	desc = "File is in sync again: allow new warnings",
	callback = function(ev) vim.b[ev.buf].cfg_autoreload_warned = nil end,
})

-- Buffers already open (e.g. after :ConfigReload).
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
	watch(buf)
end

return M
