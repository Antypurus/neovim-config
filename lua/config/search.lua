-- Repo-wide search with two modes. <Tab> in the picker switches between them:
--
--   exact (default)  ripgrep as typed: regex, smart-case (<A-r> = literal).
--   fuzzy            ripgrep with a subsequence pattern: "vecpush" matches
--                    `vec.push_back`, `vector_push`. Space-separated words must
--                    appear in order. Hits are ranked best-first by snacks'
--                    fuzzy scorer (the same one the file picker uses).
--
-- ripgrep does the scanning in both modes, so it stays fast on large repos.
-- Fuzzy mode waits for 3+ characters, and the search runs in rg either way.
-- Extra rg flags still work after " -- ", e.g. `alloc -- -g=*.cpp`.
-- <A-e> filters by file type (config/extfilter.lua).
local M = {}

local MIN_FUZZY = 3
local PER_FILE_CAP = 50 -- fuzzy: max hits per file, keeps broad queries responsive

-- Rust-regex metacharacters
local function escape(ch) return (ch:gsub("[%.%+%*%?%(%)%|%[%]%{%}%^%$#&%-~\\]", "\\%0")) end

--- "vec push" -> v.*?e.*?c.*?p.*?u.*?s.*?h (each word's chars in order, words in order)
function M.fuzzy_regex(query)
	local words = {}
	for _, word in ipairs(vim.split(query, "%s+", { trimempty = true })) do
		local chars = vim.tbl_map(escape, vim.fn.split(word, "\\zs")) -- UTF-8 aware
		words[#words + 1] = table.concat(chars, ".*?")
	end
	return table.concat(words, ".*?")
end

local function finder(opts, ctx)
	local grep = require("snacks.picker.source.grep").grep
	if not opts.fuzzy then return grep(opts, ctx) end

	-- Keep snacks' " -- <rg args>" syntax: only the pattern part goes fuzzy.
	local search = ctx.filter.search
	local query, rest = search:match("^(.-)(%s+%-%-%s.*)$")
	query, rest = query or search, rest or ""
	if #query:gsub("%s", "") < MIN_FUZZY then return function() end end

	local fctx = setmetatable({ filter = setmetatable({ search = M.fuzzy_regex(query) .. rest }, { __index = ctx.filter }) }, { __index = ctx })
	local fopts = vim.tbl_extend("force", opts, {
		regex = true,
		args = vim.list_extend({ "--max-count", tostring(PER_FILE_CAP) }, opts.args or {}),
	})
	local inner = grep(fopts, fctx)

	local scorer = require("snacks.picker.core.matcher").new({ fuzzy = true, smartcase = true, ignorecase = true })
	scorer:init(query)
	return function(cb)
		inner(function(item)
			-- item.text = "<file>:<line>:<col>:<content>". Score only the content.
			local content = item.text:sub(#item.file + 2):match("^%d+:%d+:(.*)$") or item.text
			item.score_add = scorer:match({ text = content, idx = 1, score = 0 })
			cb(item)
		end)
	end
end

local function swap_mode(picker)
	picker.opts.fuzzy = not picker.opts.fuzzy
	-- Exact mode keeps rg's file order. Fuzzy mode ranks by score.
	picker.opts.matcher.sort_empty = picker.opts.fuzzy
	picker.list:set_target()
	picker:find()
end

---@param opts? table extra snacks picker options (cwd, hidden, exclude, ...)
function M.grep(opts)
	return Snacks.picker.grep(require("config.extfilter").with(vim.tbl_deep_extend("force", {
		title = "Search repo",
		finder = finder,
		fuzzy = false,
		matcher = { sort_empty = false },
		toggles = { fuzzy = "fuzzy" }, -- shows "fuzzy" in the title flags when on
		actions = { swap_mode = swap_mode },
		win = {
			input = { keys = { ["<Tab>"] = { "swap_mode", mode = { "i", "n" } } } },
			list = { keys = { ["<Tab>"] = { "swap_mode", mode = { "n", "x" } } } },
		},
	}, opts or {})))
end

return M
