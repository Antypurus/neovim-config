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
-- Gutter: number first, then signs (git, diagnostics, breakpoints). The sign
-- cells double as the gap before the code, instead of sitting empty at the left
-- edge, and the number column is only as wide as the file needs.
o.signcolumn = "yes"
o.numberwidth = 1
o.statuscolumn = "%l%s"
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

-- Tools unpacked by scripts/offline.lua live in data/bin (single binaries,
-- e.g. lazygit) and data/tools/<name> (programs that need the libraries
-- shipped next to them, e.g. plantuml on Linux/Windows). Put those dirs first
-- on PATH, if they exist.
do
	local data = vim.fn.stdpath("data")
	local sep = vim.fn.has("win32") == 1 and ";" or ":"
	local dirs = { vim.fs.joinpath(data, "bin") }
	local tools = vim.fs.joinpath(data, "tools")
	if vim.uv.fs_stat(tools) then
		for name, kind in vim.fs.dir(tools) do
			if kind == "directory" then dirs[#dirs + 1] = vim.fs.joinpath(tools, name) end
		end
	end
	for _, d in ipairs(dirs) do
		if vim.uv.fs_stat(d) and not (vim.env.PATH or ""):find(d, 1, true) then vim.env.PATH = d .. sep .. vim.env.PATH end
	end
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
	-- Short version at the end of each line. The cursor line shows the full,
	-- wrapped messages below it instead (config/diagnostic_lines.lua), also
	-- after ]d / [d.
	virtual_text = { current_line = false },
	virtual_lines = false,
})
