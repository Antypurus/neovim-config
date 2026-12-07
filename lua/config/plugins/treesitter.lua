-- Tree-sitter. Highlighting is built into Neovim. nvim-treesitter supplies the
-- queries and the online installer. nvim-treesitter-textobjects supplies
-- function/class motions (its queries are on 'rtp' directly). Parsers live in
-- stdpath("data")/site/{parser,queries}. Offline, scripts/offline.lua compiles
-- them there.
local util = require("config.util")
local pack = require("config.pack")
local machine = require("config.machine")

local group = vim.api.nvim_create_augroup("config.treesitter", { clear = true })

-- The first buffer of a language pays a one-time query compile (about 120 ms
-- for cpp, which inherits c). Run that after the screen has drawn, so opening
-- a file never blocks on it. Languages already compiled start synchronously
-- (no flicker).
-- Compound filetypes use their base parser.
vim.treesitter.language.register("yaml", "yaml.docker-compose")
vim.treesitter.language.register("hcl", "hcl.docker-bake")

_G.__cfg_ts_warm = _G.__cfg_ts_warm or {}
local warm = _G.__cfg_ts_warm

vim.api.nvim_create_autocmd("FileType", {
	group = group,
	callback = function(ev)
		if vim.b[ev.buf].bigfile or util.is_big(ev.buf) then return end
		local lang = vim.treesitter.language.get_lang(ev.match)
		if not lang or not vim.treesitter.language.add(lang) then return end
		if warm[lang] then
			pcall(vim.treesitter.start, ev.buf, lang)
			return
		end
		vim.defer_fn(function()
			if not vim.api.nvim_buf_is_valid(ev.buf) or vim.bo[ev.buf].filetype ~= ev.match then return end
			pcall(vim.treesitter.start, ev.buf, lang)
			warm[lang] = true
		end, 0)
	end,
})

-- Online: install whatever parsers are missing once startup is done.
-- nvim-treesitter's install() is async and skips parsers that are already
-- installed.
if pack.has("nvim-treesitter") and not machine.offline then
	util.lazy("ts-install", "UIEnter", function()
		vim.defer_fn(function()
			if vim.fn.executable("tree-sitter") == 0 then return end
			local nts = require("nvim-treesitter")
			if type(nts.get_installed) ~= "function" then
				-- An old `master`-branch copy is shadowing ours (see :PackStatus).
				vim.notify("nvim-treesitter: incompatible copy on 'rtp' (not main branch). Skipping parser install.", vim.log.levels.WARN)
				return
			end
			local installed = {}
			for _, l in ipairs(nts.get_installed("parsers")) do
				installed[l] = true
			end
			-- Keep pack-manifest.json (offline boxes) in sync with the parser list.
			-- It is only rewritten when its content changes.
			pcall(function() require("config.offline").write_manifest() end)
			local todo = vim.tbl_filter(function(l) return not installed[l] end, require("config.plugins.spec").parsers)
			if #todo == 0 then return end
			-- force: install() counts a language as present if only its queries
			-- exist. `todo` only holds parsers whose binary is missing.
			nts.install(todo, { force = true }):await(vim.schedule_wrap(function()
				-- Turn highlighting on in buffers that were opened before their parser existed.
				for _, buf in ipairs(vim.api.nvim_list_bufs()) do
					if vim.api.nvim_buf_is_loaded(buf) and not vim.treesitter.highlighter.active[buf] and vim.bo[buf].filetype ~= "" then
						vim.api.nvim_exec_autocmds("FileType", { group = group, buffer = buf, modeline = false })
					end
				end
			end))
		end, 100)
	end)
end

-- Parser versions are pinned by nvim-treesitter, so its queries match them.
-- When the plugin itself updates, rebuild the parsers to match.
if pack.has("nvim-treesitter") and not machine.offline then
	vim.api.nvim_create_autocmd("PackChanged", {
		group = group,
		callback = function(ev)
			if ev.data.spec.name == "nvim-treesitter" and ev.data.kind == "update" then
				vim.schedule(function()
					if not ev.data.active then vim.cmd.packadd("nvim-treesitter") end
					require("nvim-treesitter").update()
				end)
			end
		end,
	})
end

-- Motions: ]f/[f function start, ]F/[F function end, ]k/[k class,
-- ]a/[a parameter. <C-Down>/<C-Up> are aliases for next/previous function.
if pack.has("nvim-treesitter-textobjects") then
	require("nvim-treesitter-textobjects").setup({ move = { set_jumps = true } })
	local move = function(fn, query)
		return function() require("nvim-treesitter-textobjects.move")[fn](query, "textobjects") end
	end
	local map = util.map
	local nxo = { "n", "x", "o" }
	map(nxo, "]f", move("goto_next_start", "@function.outer"), "Next function")
	map(nxo, "[f", move("goto_previous_start", "@function.outer"), "Previous function")
	map(nxo, "]F", move("goto_next_end", "@function.outer"), "Next function end")
	map(nxo, "[F", move("goto_previous_end", "@function.outer"), "Previous function end")
	map(nxo, "]k", move("goto_next_start", "@class.outer"), "Next class")
	map(nxo, "[k", move("goto_previous_start", "@class.outer"), "Previous class")
	map(nxo, "]a", move("goto_next_start", "@parameter.inner"), "Next parameter")
	map(nxo, "[a", move("goto_previous_start", "@parameter.inner"), "Previous parameter")
	map("n", "<C-Down>", move("goto_next_start", "@function.outer"), "Next function")
	map("n", "<C-Up>", move("goto_previous_start", "@function.outer"), "Previous function")

	local swap = function(fn) return function() require("nvim-treesitter-textobjects.swap")[fn]("@parameter.inner") end end
	map("n", "<leader>cs", swap("swap_next"), "Swap parameter with next")
	map("n", "<leader>cS", swap("swap_previous"), "Swap parameter with previous")
end
