local M = {}

-- State that has to survive :ConfigReload lives in globals. Reload only unloads
-- `config.*` modules.
_G.__cfg_maps = _G.__cfg_maps or {}
_G.__cfg_lazy = _G.__cfg_lazy or {}

--- Global keymap that is removed on reload, so a deleted mapping really goes away.
---@param mode string|string[]
---@param lhs string
---@param rhs string|function
---@param desc? string
---@param opts? vim.keymap.set.Opts
function M.map(mode, lhs, rhs, desc, opts)
	opts = vim.tbl_extend("force", { desc = desc, silent = true }, opts or {})
	vim.keymap.set(mode, lhs, rhs, opts)
	for _, m in ipairs(type(mode) == "table" and mode or { mode }) do
		table.insert(_G.__cfg_maps, { m, lhs })
	end
end

function M.clear_maps()
	for _, m in ipairs(_G.__cfg_maps) do
		pcall(vim.keymap.del, m[1], m[2])
	end
	_G.__cfg_maps = {}
end

--- Run `fn` once, on the first of `events`. If it already ran (for example on
--- :ConfigReload), run it again right away so config changes apply.
---@param name string unique id
---@param events string|string[]
---@param fn fun()
function M.lazy(name, events, fn)
	local group = vim.api.nvim_create_augroup("config.lazy." .. name, { clear = true })
	if _G.__cfg_lazy[name] then
		fn()
		return
	end
	vim.api.nvim_create_autocmd(events, {
		group = group,
		once = true,
		callback = function()
			_G.__cfg_lazy[name] = true
			fn()
		end,
	})
end

--- Return true for buffers too big for expensive features (treesitter, LSP highlight).
function M.is_big(buf)
	local ok, stat = pcall(vim.uv.fs_stat, vim.api.nvim_buf_get_name(buf))
	return ok and stat ~= nil and stat.size > 1024 * 1024
end

return M
