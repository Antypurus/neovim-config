local group = vim.api.nvim_create_augroup("config.autocmds", { clear = true })
local au = function(event, opts)
	opts.group = group
	vim.api.nvim_create_autocmd(event, opts)
end

au("TextYankPost", {
	desc = "Highlight yanked text",
	callback = function() vim.hl.on_yank() end,
})

au("FileType", {
	pattern = "rust",
	callback = function() vim.opt_local.textwidth = 200 end,
})

-- Indentation conventions per ecosystem. The default is real tabs at width 4
-- (C/C++, Go, Lua). A project's .editorconfig overrides all of this.
au("FileType", {
	desc = "4-space indent",
	pattern = { "python", "toml", "sql", "dockerfile", "cmake", "rust" },
	callback = function() vim.bo.expandtab = true end,
})
au("FileType", {
	desc = "2-space indent",
	pattern = {
		"javascript", "javascriptreact", "typescript", "typescriptreact",
		"html", "css", "scss", "json", "jsonc", "yaml", "yaml.docker-compose", "markdown",
	},
	callback = function()
		vim.bo.expandtab = true
		vim.bo.shiftwidth, vim.bo.tabstop, vim.bo.softtabstop = 2, 2, 2
	end,
})

au("VimResized", {
	desc = "Equalize splits on terminal resize",
	command = "wincmd =",
})
