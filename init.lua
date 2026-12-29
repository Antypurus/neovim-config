-- Entry point. Every module below must be safe to run more than once, because
-- <leader>rr (:ConfigReload) runs this file again in the same session.
-- See README.md for the layout and the offline workflow.

-- vim.pack and the PackChanged event arrived in 0.12. Stop early with a clear
-- message instead of a stack trace from deep inside config.pack.
if vim.fn.has("nvim-0.12") == 0 then
	vim.api.nvim_echo({
		{ ("This config needs Neovim 0.12+, found %s. Upgrade it (%s).\n"):format(
			tostring(vim.version()),
			vim.fn.has("win32") == 1 and "winget upgrade Neovim.Neovim"
				or vim.fn.has("mac") == 1 and "brew upgrade neovim"
				or "your package manager, or a release from github.com/neovim/neovim"
		), "ErrorMsg" },
	}, true, {})
	return
end

vim.loader.enable() -- byte-compile and cache Lua modules (big startup win)

-- Leader has to be set before any mapping is created.
vim.g.mapleader = " "
vim.g.maplocalleader = " "

require("config.options")
require("config.pack").setup() -- online: vim.pack / offline: vendored packadd
require("config.ui")
require("config.keymaps")
require("config.autocmds")
require("config.resize")
require("config.autoreload")
require("config.diagnostic_lines")
require("config.reload").setup()
require("config.marks")
require("config.fold")
require("config.todo")
require("config.diagrams")

-- Plugin configuration (each one skips itself if its plugin is missing).
require("config.plugins.snacks")
require("config.plugins.mini")
require("config.plugins.treesitter")
require("config.plugins.completion")
require("config.plugins.format")
require("config.plugins.docs")
require("config.plugins.markdown")
require("config.plugins.git")
require("config.plugins.rust")
require("config.plugins.debug")
require("config.plugins.tasks")
require("config.run")
require("config.plugins.wakatime")
require("config.plugins.discord")
require("config.terminal")

require("config.lsp")
