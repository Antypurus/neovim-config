-- conform.nvim. Formatting is manual: <leader>ff. Format on save is off.
-- <leader>tf turns it on for the current session (C/C++ stay excluded).
if not require("config.pack").has("conform.nvim") then return end

-- prettierd (daemon, much faster per save) when installed, else prettier.
-- If neither exists, `lsp_format = "fallback"` uses the language server.
local web = { "prettierd", "prettier", stop_after_first = true }

local opts = {
	notify_on_error = false,
	notify_no_formatters = false, -- <leader>ff shows its own, clearer message
	formatters_by_ft = {
		lua = { "stylua" },
		python = { "ruff_organize_imports", "ruff_format" },
		rust = { "rustfmt" },
		c = { "clang-format" },
		cpp = { "clang-format" },
		sh = { "shfmt" },
		bash = { "shfmt" },
		cmake = { "gersemi", "cmake_format", stop_after_first = true },
		go = { "goimports", "gofmt", stop_after_first = true }, -- gopls applies gofumpt rules
		sql = { "sql_formatter", "pg_format", stop_after_first = true },
		javascript = web,
		javascriptreact = web,
		typescript = web,
		typescriptreact = web,
		html = web,
		css = web,
		scss = web,
		json = web,
		jsonc = web,
		yaml = web,
		["yaml.docker-compose"] = web,
		markdown = web,
	},
	format_on_save = function(buf)
		local ft = vim.bo[buf].filetype
		if not vim.g.format_on_save or ft == "c" or ft == "cpp" then return end
		return { timeout_ms = 500, lsp_format = "fallback" }
	end,
}

local util = require("config.util")
local ready = false -- module-local, so :ConfigReload re-applies opts
local function ensure()
	if ready then return end
	ready = true
	require("conform").setup(opts)
end
-- Loaded on first use (<leader>ff / <leader>tf), not at startup.
-- After :ConfigReload, re-apply opts right away if it was already loaded.
if package.loaded["conform"] then ensure() end

-- Format the current buffer (or the selection in visual mode). Works in
-- every language, C/C++ included. Says so if nothing can format.
local function format()
	ensure()
	require("conform").format({ async = true, lsp_format = "fallback" }, function(err, did_edit)
		if err and err:find("No formatters available") then
			vim.notify(("No formatter for '%s' (install one, see README)"):format(vim.bo.filetype), vim.log.levels.WARN)
		elseif err then
			vim.notify("Format: " .. err, vim.log.levels.WARN)
		elseif did_edit == false and #require("conform").list_formatters_to_run(0) == 0 then
			local lsp = vim.tbl_filter(function(c) return c:supports_method("textDocument/formatting") end, vim.lsp.get_clients({ bufnr = 0 }))
			if #lsp == 0 then vim.notify("No formatter for '" .. vim.bo.filetype .. "' (install one, see README)", vim.log.levels.WARN) end
		end
	end)
end
util.map({ "n", "x" }, "<leader>ff", format, "Format buffer/selection")
util.map({ "n", "x" }, "<leader>cf", format, "Format buffer/selection")

util.map("n", "<leader>tf", function()
	ensure() -- the save hook must be registered before it can do anything
	vim.g.format_on_save = not vim.g.format_on_save
	vim.notify("Format on save: " .. (vim.g.format_on_save and "on (this session)" or "off"))
end, "Toggle format on save")
