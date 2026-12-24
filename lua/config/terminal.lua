-- Terminal (snacks.terminal, already installed, so no extra plugin).
--   <C-/>        toggle the bottom terminal (works from inside it too)
--   <leader>tt   same
--   <leader>tF   floating terminal
--   <leader>t1-3 extra bottom terminals, kept separate (e.g. server / logs / shell)
--   <Esc><Esc>   leave terminal-insert mode (scroll, search and copy the output)
--
-- Long-running commands whose output you want tracked (status, notification,
-- error list, re-run) go through tasks instead: <leader>oc (config/plugins/tasks.lua).
if not require("config.pack").has("snacks.nvim") then return end

local map = require("config.util").map

local bottom = { win = { position = "bottom", height = 0.3 } }

local function toggle(id, opts)
	return function()
		-- New bottom terminals open at the height you last dragged one to (config/resize.lua).
		if opts == bottom then bottom.win.height = require("config.resize").term_height end
		-- `count` gives each id its own terminal. Same id = same terminal.
		Snacks.terminal.toggle(nil, vim.tbl_deep_extend("force", { count = id, cwd = vim.fn.getcwd() }, opts))
	end
end

-- <C-/> arrives as <C-_> in many terminals. Map both.
for _, lhs in ipairs({ "<C-/>", "<C-_>" }) do
	map({ "n", "t" }, lhs, toggle(1, bottom), "Toggle terminal")
end
map("n", "<leader>tt", toggle(1, bottom), "Toggle terminal")
map("n", "<leader>tF", toggle(9, { win = { position = "float", border = "rounded", width = 0.85, height = 0.8 } }), "Floating terminal")
for i = 1, 3 do
	map("n", "<leader>t" .. i, toggle(i, bottom), "Terminal " .. i)
end

-- Workaround (snacks.nvim + Nvim 0.12): with a snacks terminal open (this one,
-- lazygit, ...), `:qa` only closes the terminal and Neovim keeps running.
-- snacks' per-terminal ExitPre hook rearranges windows mid-quit, which cancels it.
-- When really quitting everything, drop those hooks and end the terminal jobs
-- (as other editors do on exit), so one :qa is enough. Windows are left alone.
-- QuitPre also fires for :q of one window. Only act when the quit will exit Neovim.
vim.api.nvim_create_autocmd("QuitPre", {
	group = vim.api.nvim_create_augroup("config.terminal.quit", { clear = true }),
	callback = function()
		-- Will this quit exit Neovim? Yes for :qa/:wqa/:xa, or for :q/:wq/:x/ZZ
		-- when only one real (non-floating) window is left.
		local cmd = vim.fn.histget(":", -1)
		local tiled = vim.tbl_filter(function(w) return vim.api.nvim_win_get_config(w).relative == "" end, vim.api.nvim_list_wins())
		local exiting = cmd:match("^%s*w?qa") or cmd:match("^%s*xa") or #tiled <= 1
		if not exiting then return end
		for _, ac in ipairs(vim.api.nvim_get_autocmds({ event = "ExitPre" })) do
			if ac.group_name and ac.group_name:match("^snacks") then pcall(vim.api.nvim_del_autocmd, ac.id) end
		end
		for _, b in ipairs(vim.api.nvim_list_bufs()) do
			if vim.b[b].snacks_terminal ~= nil and vim.bo[b].channel > 0 then pcall(vim.fn.jobstop, vim.bo[b].channel) end
		end
	end,
})

--- Is this buffer a snacks terminal running lazygit?
local function is_lazygit(buf)
	local t = vim.b[buf].snacks_terminal
	if not t then return false end
	local cmd = type(t.cmd) == "table" and table.concat(t.cmd, " ") or tostring(t.cmd or "")
	return cmd:find("lazygit", 1, true) ~= nil
end

--- Close lazygit (window + process), if it's open. Returns true if it was.
function _G.__cfg_close_lazygit()
	local closed = false
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_valid(buf) and is_lazygit(buf) then
			pcall(vim.api.nvim_buf_delete, buf, { force = true })
			closed = true
		end
	end
	return closed
end

-- Terminal buffers: clean gutter, long scrollback, double-Esc behaviour:
--   lazygit           <Esc> goes to lazygit instantly. A double-tap closes lazygit.
--   snacks terminals  snacks' own instant double-<Esc> -> normal mode (kept)
--   other terminals   (:terminal, task/debug output) <Esc><Esc> -> normal mode,
--                     or close a debugged program's output once it has finished
-- (<C-w> is left alone so the shell's delete-word still works.)
vim.api.nvim_create_autocmd("TermOpen", {
	group = vim.api.nvim_create_augroup("config.terminal", { clear = true }),
	callback = function(ev)
		vim.wo.number, vim.wo.relativenumber, vim.wo.signcolumn = false, false, "no"
		vim.bo[ev.buf].scrollback = 50000
		local o = { buffer = ev.buf }
		if is_lazygit(ev.buf) then
			local last = 0
			vim.keymap.set("t", "<Esc>", function()
				local now = vim.uv.now()
				if now - last < 400 then
					last = 0
					vim.schedule(_G.__cfg_close_lazygit)
					return ""
				end
				last = now
				return "<Esc>"
			end, vim.tbl_extend("force", o, { expr = true, desc = "lazygit: Esc (double-tap closes)" }))
		elseif not vim.b[ev.buf].snacks_terminal then
			-- In a debugged program's output terminal whose program has finished there
			-- is nothing left to type into: close the debug output, like the build panel.
			-- Checked on keypress, since nvim-dap names the buffer after TermOpen.
			vim.keymap.set("t", "<Esc><Esc>", function()
				local ok, dbg = pcall(require, "config.plugins.debug")
				local job = vim.b[ev.buf].terminal_job_id
				if ok and type(dbg) == "table" and dbg.is_output_buf(ev.buf) and job and vim.fn.jobwait({ job }, 0)[1] ~= -1 then
					vim.cmd.stopinsert()
					vim.schedule(dbg.close_output)
					return
				end
				vim.api.nvim_feedkeys(vim.keycode([[<C-\><C-n>]]), "n", false)
			end, vim.tbl_extend("force", o, { desc = "Terminal: normal mode (finished debug output: close)" }))
		end
	end,
})
