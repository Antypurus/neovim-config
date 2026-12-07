-- Two ways to reload:
--   <leader>rr / :ConfigReload  in place, takes a few ms. Unloads every
--       `config.*` module and runs init.lua again. Tracked keymaps and augroups
--       are cleared first, so removed mappings/autocmds really go away.
--   <leader>rR / :restart       full process restart (built into 0.12). The
--       session (buffers, windows, cwd) is saved and restored. Use this after
--       changing plugin internals that don't support re-setup (e.g. blink.cmp
--       keymaps) or after installing new parsers.
local M = {}

function M.reload()
	require("config.util").clear_maps()
	for name in pairs(package.loaded) do
		if name == "config" or name:match("^config%.") then package.loaded[name] = nil end
	end
	local start = vim.uv.hrtime()
	local ok, err = pcall(dofile, vim.env.MYVIMRC)
	if ok then
		vim.notify(("Config reloaded (%.1f ms)"):format((vim.uv.hrtime() - start) / 1e6))
	else
		vim.notify("Config reload failed:\n" .. tostring(err), vim.log.levels.ERROR)
	end
end

function M.setup()
	local map = require("config.util").map
	vim.api.nvim_create_user_command("ConfigReload", M.reload, { desc = "Reload Neovim config in place" })
	map("n", "<leader>rr", M.reload, "Reload config")
	map("n", "<leader>rR", "<cmd>restart<CR>", "Restart Neovim (keeps session)")

	local group = vim.api.nvim_create_augroup("config.reload", { clear = true })
	if require("config.machine").auto_reload then
		vim.api.nvim_create_autocmd("BufWritePost", {
			group = group,
			pattern = vim.fs.normalize(vim.fn.stdpath("config")) .. "/*.lua", -- forward slashes: valid on Windows too
			callback = function(ev)
				if not ev.file:gsub("\\", "/"):match("/scripts/") then vim.schedule(M.reload) end
			end,
		})
	end
end

return M
