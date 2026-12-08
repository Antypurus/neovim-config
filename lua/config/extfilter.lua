-- File-type filter for the file and search pickers.
--   <A-e> inside the picker: choose a filter (C/C++, Rust, Python, Go, ...),
--   the current file's extension, or type your own. Choose "No filter" to clear.
-- The active filter shows in the picker title and stays when you re-run or
-- swap modes (<Tab> in repo search).
--
-- Custom syntax: comma/space separated. `cpp h` = extensions, `*.inl` or
-- `src/**` = globs, `!*_test.go` excludes.
-- Works in: <C-o>/<leader>sf files, <C-S-f>/<leader>sg grep, <leader>st TODOs.
local M = {}

M.presets = {
	{ "C/C++", { "*.c", "*.h", "*.cc", "*.cpp", "*.cxx", "*.hh", "*.hpp", "*.hxx", "*.inl", "*.ipp" } },
	{ "Rust", { "*.rs" } },
	{ "Python", { "*.py", "*.pyi" } },
	{ "Go", { "*.go" } },
	{ "TS/JS", { "*.ts", "*.tsx", "*.js", "*.jsx", "*.mjs", "*.cjs" } },
	{ "HTML/CSS", { "*.html", "*.css", "*.scss" } },
	{ "SQL", { "*.sql" } },
	{ "Shell", { "*.sh", "*.bash", "*.zsh", "*.ps1" } },
	{ "CMake", { "CMakeLists.txt", "*.cmake" } },
	{ "Docker", { "Dockerfile", "*.dockerfile", "Dockerfile.*", "*compose*.yml", "*compose*.yaml" } },
	{ "Lua", { "*.lua" } },
	{ "Config (json/yaml/toml)", { "*.json", "*.jsonc", "*.yaml", "*.yml", "*.toml", "*.ini" } },
	{ "Markdown", { "*.md" } },
}

--- "cpp, h *.inl !*_test.go" -> globs
function M.parse(text)
	local globs = {}
	for item in text:gmatch("[^,%s]+") do
		local neg, body = item:match("^(!?)(.*)$")
		if body ~= "" then
			if not body:find("[*/?%[]") and not body:find("^%u") then body = "*." .. body:gsub("^%.", "") end
			globs[#globs + 1] = neg .. body
		end
	end
	return globs
end

local function base_title(picker)
	picker._ext_base_title = picker._ext_base_title or picker.title
	return picker._ext_base_title
end

--- Apply globs to a running picker (grep- or files-style) and re-run it.
function M.apply(picker, globs, label)
	if picker.opts.finder == "files" or picker.opts.source == "files" then
		-- Files: ripgrep takes any glob. Keep the user's own args separate.
		picker._ext_args = picker._ext_args or picker.opts.args or {}
		local args = vim.deepcopy(picker._ext_args)
		for _, g in ipairs(globs) do
			vim.list_extend(args, { "-g", g })
		end
		picker.opts.args = args
		if #globs > 0 then picker.opts.cmd = "rg" end
	else
		picker.opts.glob = #globs > 0 and globs or nil
	end
	picker.title = #globs > 0 and ("%s [%s]"):format(base_title(picker), label) or base_title(picker)
	picker:update_titles()
	picker.list:set_target()
	picker:find()
end

--- Picker action: choose a filter.
function M.action(picker)
	local cur_ext = vim.fn.fnamemodify(picker.opts.ext_origin or "", ":e")
	local choices = { { label = "No filter", globs = {} } }
	if cur_ext ~= "" then choices[#choices + 1] = { label = "This file's type (." .. cur_ext .. ")", globs = { "*." .. cur_ext }, short = "*." .. cur_ext } end
	for _, p in ipairs(M.presets) do
		choices[#choices + 1] = { label = p[1], globs = p[2] }
	end
	choices[#choices + 1] = { label = "Custom…", custom = true }

	-- Snacks' own select/input (not vim.ui.*), so it always looks the same
	-- and stacks cleanly on top of the picker it was opened from.
	Snacks.picker.select(choices, {
		prompt = "Filter files",
		format_item = function(c) return c.globs and #c.globs > 0 and ("%s  %s"):format(c.label, table.concat(c.globs, " ")) or c.label end,
	}, function(choice)
		if not choice then return end
		if choice.custom then
			Snacks.input({ prompt = "Extensions/globs (e.g. cpp h *.inl !*_test.go)" }, function(text)
				if not text or vim.trim(text) == "" then return end
				local globs = M.parse(text)
				M.apply(picker, globs, table.concat(globs, " "))
			end)
		else
			M.apply(picker, choice.globs, choice.short or choice.label)
		end
	end)
end

--- Merge into snacks picker options: adds the <A-e> key and action.
function M.with(opts)
	return vim.tbl_deep_extend("force", opts or {}, {
		ext_origin = vim.api.nvim_buf_get_name(0), -- file you were in, for "This file's type"
		actions = { ext_filter = M.action },
		win = {
			input = { keys = { ["<A-e>"] = { "ext_filter", mode = { "i", "n" }, desc = "Filter by file type" } } },
			list = { keys = { ["<A-e>"] = { "ext_filter", mode = { "n" }, desc = "Filter by file type" } } },
		},
	})
end

return M
