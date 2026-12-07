-- Entry point. Every module below must be safe to run more than once, because
-- <leader>rr (:ConfigReload) runs this file again in the same session.
-- See README.md for the layout and the offline workflow.

vim.loader.enable() -- byte-compile and cache Lua modules (big startup win)

-- Leader has to be set before any mapping is created.
vim.g.mapleader = " "
vim.g.maplocalleader = " "

require("config.options")
require("config.pack").setup() -- online: vim.pack / offline: vendored packadd
require("config.ui")
require("config.keymaps")
require("config.autocmds")
require("config.reload").setup()
require("config.marks")
require("config.fold")
require("config.todo")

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
require("config.plugins.wakatime")
require("config.terminal")

require("config.lsp")
