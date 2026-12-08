-- TODO/FIXME tracking. One keyword list drives both:
--   * highlighting in buffers (mini.hipatterns, config/plugins/mini.lua)
--   * searching (snacks picker on ripgrep): repo-wide or current file
--
--   <leader>st  TODOs in the repo (type to fuzzy-filter, e.g. "fixme parser")
--   <leader>sT  TODOs in the current file
--   ]t / [t     next / previous TODO in the buffer
--
-- Keywords match as whole uppercase words (TODO, TODO:, TODO(name):).
local M = {}

--- keyword -> highlight group (mini.hipatterns' groups follow the theme)
M.keywords = {
	FIXME = "MiniHipatternsFixme",
	BUG = "MiniHipatternsFixme",
	HACK = "MiniHipatternsHack",
	WARN = "MiniHipatternsHack",
	XXX = "MiniHipatternsHack",
	TODO = "MiniHipatternsTodo",
	NOTE = "MiniHipatternsNote",
	PERF = "MiniHipatternsNote",
}

local names = vim.tbl_keys(M.keywords)
table.sort(names)
-- ripgrep / Rust regex
M.rg_pattern = "\\b(" .. table.concat(names, "|") .. ")\\b"
-- Vim regex for ]t / [t
M.vim_pattern = "\\v\\C<(" .. table.concat(names, "|") .. ")>"

--- mini.hipatterns highlighters, one per keyword
function M.highlighters()
	local hl = {}
	for kw, group in pairs(M.keywords) do
		hl[kw:lower()] = { pattern = "%f[%w]()" .. kw .. "()%f[%W]", group = group }
	end
	return hl
end

local exclude = { "build", "ThirdParty", ".cache", "target", "__pycache__", ".venv", "node_modules" }

function M.pick(scope)
	local opts = {
		title = scope == "file" and "TODOs (file)" or "TODOs (repo)",
		search = M.rg_pattern,
		regex = true,
		live = false, -- run once. The prompt then fuzzy-filters the hits
		hidden = true,
		exclude = exclude,
		args = { "--case-sensitive" },
	}
	if scope == "file" then
		local file = vim.api.nvim_buf_get_name(0)
		if file == "" then return end
		opts.dirs = { file }
	else
		opts.cwd = Snacks.git.get_root() or vim.fn.getcwd()
	end
	Snacks.picker.grep(scope == "file" and opts or require("config.extfilter").with(opts))
end

function M.jump(forward)
	if vim.fn.search(M.vim_pattern, forward and "w" or "bw") == 0 then vim.notify("No TODOs in this buffer", vim.log.levels.INFO) end
end

local map = require("config.util").map
if require("config.pack").has("snacks.nvim") then
	map("n", "<leader>st", function() M.pick("repo") end, "TODOs (repo)")
	map("n", "<leader>sT", function() M.pick("file") end, "TODOs (file)")
end
map("n", "]t", function() M.jump(true) end, "Next TODO")
map("n", "[t", function() M.jump(false) end, "Previous TODO")

return M
