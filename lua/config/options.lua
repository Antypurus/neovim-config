local machine = require("config.machine")
local o = vim.o

vim.g.have_nerd_font = machine.nerd_font

-- Startup/latency: skip remote-plugin providers we never use (each costs a
-- probe at startup) and builtin plugins with no use here.
vim.g.loaded_python3_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_node_provider = 0
vim.g.loaded_gzip = 1
vim.g.loaded_tarPlugin = 1
vim.g.loaded_zipPlugin = 1
vim.g.loaded_tutor_mode_plugin = 1
vim.g.loaded_2html_plugin = 1

-- UI
o.number = true
o.mouse = "a"
o.showmode = false -- statusline shows it
o.signcolumn = "yes"
o.cursorline = true
o.scrolloff = 10
o.splitright = true
o.splitbelow = true
o.termguicolors = true
o.winborder = "rounded"
o.list = false
o.inccommand = "split"
o.confirm = true
-- Soft wrapping: long lines wrap at word boundaries, keep their indent, and
-- mark continuations. Scrolling moves by screen line, so long wrapped lines
-- don't jump.
o.wrap = true
o.linebreak = true
o.breakindent = true
o.breakindentopt = "shift:2"
o.showbreak = "↪ "
o.smoothscroll = true
o.pumheight = 15
o.synmaxcol = 300 -- stop regex highlighting on very long lines

-- Search
o.ignorecase = true
o.smartcase = true

-- Responsiveness
o.updatetime = 250 -- CursorHold (LSP highlight) and swap writes
o.timeoutlen = 300
o.ttimeoutlen = 10

-- Files
o.undofile = true
o.swapfile = false

-- Indentation: real tabs, 4 wide
o.tabstop = 4
o.shiftwidth = 4
o.softtabstop = 4
o.expandtab = false

-- Tools unpacked by scripts/offline.lua (e.g. lazygit) live in data/bin.
-- Put that dir first on PATH, if it exists.
do
	local bin = vim.fs.joinpath(vim.fn.stdpath("data"), "bin")
	local sep = vim.fn.has("win32") == 1 and ";" or ":"
	if vim.uv.fs_stat(bin) and not (vim.env.PATH or ""):find(bin, 1, true) then vim.env.PATH = bin .. sep .. vim.env.PATH end
end

-- Clipboard is set after startup. The provider probe (pbcopy/xclip/...) is slow.
vim.schedule(function() o.clipboard = "unnamedplus" end)

-- Windows: use PowerShell 7 as the shell when available (see :h shell-powershell).
if vim.fn.has("win32") == 1 and vim.fn.executable("pwsh") == 1 then
	o.shell = "pwsh"
	o.shellcmdflag = "-NoLogo -NoProfile -ExecutionPolicy RemoteSigned -Command "
		.. "[Console]::InputEncoding=[Console]::OutputEncoding=[System.Text.UTF8Encoding]::new();"
		.. "$PSDefaultParameterValues['Out-File:Encoding']='utf8';$PSStyle.OutputRendering='plaintext';"
	o.shellredir = '2>&1 | %%{ "$_" } | Out-File %s; exit $LastExitCode'
	o.shellpipe = '2>&1 | %%{ "$_" } | Tee-Object %s; exit $LastExitCode'
	o.shellquote = ""
	o.shellxquote = ""
end

-- Filetypes Neovim doesn't detect on its own. Compose and bake files get
-- compound types, so docker language servers attach while yaml/hcl tooling
-- keeps working.
vim.filetype.add({
	filename = {
		["docker-bake.hcl"] = "hcl.docker-bake",
		["docker-bake.override.hcl"] = "hcl.docker-bake",
	},
	-- Priority so these beat the builtin `*.yaml` -> yaml extension rule.
	pattern = {
		["docker%-compose[%w%.%-_]*%.ya?ml"] = { "yaml.docker-compose", { priority = 10 } },
		["compose[%w%.%-_]*%.ya?ml"] = { "yaml.docker-compose", { priority = 10 } },
	},
})

-- Per-project .nvim.lua / .exrc (asks before trusting a file)
o.exrc = true

vim.diagnostic.config({
	update_in_insert = false,
	severity_sort = true,
	float = { border = "rounded", source = "if_many" },
	underline = { severity = { min = vim.diagnostic.severity.WARN } },
	virtual_text = true,
	virtual_lines = false,
	jump = { float = true },
})
