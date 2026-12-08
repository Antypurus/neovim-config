-- LSP: Neovim's native client plus nvim-lspconfig's server definitions
-- (lsp/*.lua on 'rtp'). Only the overrides live here. Servers come from the
-- system (brew/apt/winget/scoop, rustup, go install, pip/uv, npm), not mason.
-- That works the same online, offline and on every OS. A server is enabled
-- only if its executable is on PATH. Where several servers cover a language,
-- the first one found wins (see `prefer`).
-- Rust is handled by rustaceanvim (config/plugins/rust.lua).
--
-- 0.12 defaults: K hover, grn rename, gra code action, grr references,
-- gri implementation, grt type definition, gO symbols, <C-s> (insert)
-- signature help, [d ]d diagnostics.

local offline = require("config.machine").offline

---@type table<string, vim.lsp.Config>
local overrides = {
	clangd = {
		cmd = {
			"clangd",
			"--background-index",
			"--clang-tidy",
			"--header-insertion=never",
			"--completion-style=detailed",
			"--function-arg-placeholders=false",
			"--pch-storage=memory", -- faster reparses, more RAM
		},
	},
	basedpyright = { settings = { basedpyright = { analysis = { typeCheckingMode = "standard" } } } },
	lua_ls = {
		settings = {
			Lua = {
				runtime = { version = "LuaJIT", path = { "lua/?.lua", "lua/?/init.lua" } },
				workspace = { checkThirdParty = false, library = { vim.env.VIMRUNTIME, "${3rd}/luv/library" } },
			},
		},
	},
	gopls = {
		settings = {
			gopls = {
				gofumpt = true,
				staticcheck = true,
				usePlaceholders = false,
				analyses = { unusedparams = true, unusedwrite = true, nilness = true, shadow = true },
				hints = {
					assignVariableTypes = true,
					compositeLiteralFields = true,
					constantValues = true,
					functionTypeParameters = true,
					parameterNames = true,
					rangeVariableTypes = true,
				},
			},
		},
	},
	vtsls = {
		settings = {
			vtsls = { autoUseWorkspaceTsdk = true }, -- use the project's TypeScript version
			typescript = {
				updateImportsOnFileMove = { enabled = "always" },
				inlayHints = {
					parameterNames = { enabled = "literals" },
					variableTypes = { enabled = false },
					functionLikeReturnTypes = { enabled = true },
				},
			},
		},
	},
	yamlls = {
		settings = {
			yaml = {
				-- The schema store is fetched from the internet. Off on air-gapped boxes.
				schemaStore = { enable = not offline, url = offline and "" or nil },
				format = { enable = false }, -- prettier does it
			},
		},
	},
}

-- Servers whose lspconfig `cmd` is a function (it looks in node_modules/.bin
-- first). We can't read their executable from the config, so name it here.
local bins = {
	ts_ls = "typescript-language-server",
	eslint = "vscode-eslint-language-server",
	html = "vscode-html-language-server",
	cssls = "vscode-css-language-server",
	jsonls = "vscode-json-language-server",
	yamlls = "yaml-language-server",
	gopls = "gopls",
}

-- Each entry is one slot. A list means "first available wins".
local servers = {
	"clangd",
	{ "basedpyright", "pyright" },
	"ruff",
	"bashls",
	"lua_ls",
	{ "neocmake", "cmake" },
	"taplo",
	"gopls",
	{ "vtsls", "ts_ls" },
	"eslint",
	"html",
	"cssls",
	"jsonls",
	"yamlls",
	-- docker-language-server covers Dockerfile + compose + bake. Otherwise use the older pair.
	{ "docker_language_server", { "dockerls", "docker_compose_language_service" } },
	"sqls", -- (sql-language-server dropped: unmaintained, crashes on start)
	"postgres_lsp",
}
if not require("config.pack").has("rustaceanvim") then table.insert(servers, "rust_analyzer") end

for name, cfg in pairs(overrides) do
	vim.lsp.config(name, cfg)
end

-- Picking servers is too slow for startup: loading ~20 lspconfig definitions
-- plus one executable() per candidate cost ~136 ms on Windows, where every
-- miss scans all of PATH x PATHEXT (~5 ms each). So it runs after startup in a
-- coroutine that yields after each candidate: one check (a few ms) per
-- event-loop turn, with input handled in between.
-- Enabling later is fine: vim.lsp.enable re-runs FileType for open buffers, so
-- a file opened at startup still gets its server. Everything is enabled in a
-- single call at the end, so that re-run happens once.
local function available(name)
	local ok_
	if bins[name] then
		ok_ = vim.fn.executable(bins[name]) == 1
	else
		local ok, cfg = pcall(function() return vim.lsp.config[name] end)
		local cmd = ok and cfg and cfg.cmd
		-- A function cmd hides its binary: let it try (add it to `bins`).
		ok_ = type(cmd) == "function" or (type(cmd) == "table" and vim.fn.executable(cmd[1]) == 1)
	end
	coroutine.yield()
	return ok_
end

-- Returns the names to enable for one slot (nil = nothing available).
local function pick(slot)
	if type(slot) == "string" then return available(slot) and { slot } or nil end
	for _, choice in ipairs(slot) do
		local found = {}
		for _, name in ipairs(type(choice) == "table" and choice or { choice }) do
			if available(name) then found[#found + 1] = name end
		end
		if #found > 0 then return found end
	end
end

local enabled, resolved = {}, false
local function each_name(slot, fn)
	if type(slot) == "string" then return fn(slot) end
	for _, c in ipairs(slot) do
		each_name(c, fn)
	end
end

local function resolve()
	for _, slot in ipairs(servers) do
		for _, name in ipairs(pick(slot) or {}) do
			enabled[name] = true
		end
	end
	-- Enable the chosen ones. Explicitly disable every other candidate, so a
	-- :ConfigReload after installing/removing a server takes effect.
	local on, off = {}, {}
	for _, s in ipairs(servers) do
		each_name(s, function(name) table.insert(enabled[name] and on or off, name) end)
	end
	local function apply()
		vim.lsp.enable(off, false)
		vim.lsp.enable(on, true)
		resolved = true
	end
	-- vim.lsp.enable only re-runs FileType for open buffers once startup is
	-- over, so if we got here first, wait for it.
	if vim.v.vim_did_enter == 1 then
		apply()
	else
		vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = apply })
	end
end

local co = coroutine.create(resolve)
_G.__cfg_lsp_co = co -- a :ConfigReload mid-way abandons the old run
local function step()
	if _G.__cfg_lsp_co ~= co or coroutine.status(co) == "dead" then return end
	local ok, err = coroutine.resume(co)
	if not ok then
		vim.notify("config.lsp: " .. tostring(err), vim.log.levels.ERROR)
	elseif coroutine.status(co) ~= "dead" then
		vim.defer_fn(step, 0)
	end
end
vim.defer_fn(step, 0)

---------------------------------------------------------------------------
-- Per-buffer setup on attach
---------------------------------------------------------------------------
local group = vim.api.nvim_create_augroup("config.lsp", { clear = true })

vim.api.nvim_create_autocmd("LspAttach", {
	group = group,
	callback = function(ev)
		local buf = ev.buf
		local client = assert(vim.lsp.get_client_by_id(ev.data.client_id))
		local m = function(mode, lhs, rhs, desc) vim.keymap.set(mode, lhs, rhs, { buffer = buf, desc = desc }) end
		local pick_ = _G.__cfg_lsp_pickers or {}

		m("n", "gd", pick_.definition or vim.lsp.buf.definition, "Definition")
		m("n", "gD", pick_.declaration or vim.lsp.buf.declaration, "Declaration")
		m("n", "grr", pick_.references or vim.lsp.buf.references, "References")
		m("n", "gri", pick_.implementation or vim.lsp.buf.implementation, "Implementation")
		m("n", "grt", pick_.type_definition or vim.lsp.buf.type_definition, "Type definition")
		if pick_.incoming_calls then
			m("n", "grc", pick_.incoming_calls, "Incoming calls")
			m("n", "grC", pick_.outgoing_calls, "Outgoing calls")
		end
		m("n", "<F2>", vim.lsp.buf.rename, "Rename")
		m("n", "<leader>cr", vim.lsp.buf.rename, "Rename")
		m({ "n", "x" }, "<leader>ca", vim.lsp.buf.code_action, "Code action")

		if client.name == "clangd" then
			m("n", "<F4>", "<cmd>LspClangdSwitchSourceHeader<CR>", "Switch source/header")
			m("n", "<leader>ch", "<cmd>LspClangdSwitchSourceHeader<CR>", "Switch source/header")
		end

		if client:supports_method("textDocument/inlayHint", buf) then
			m("n", "<leader>th", function()
				vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled({ bufnr = buf }), { bufnr = buf })
			end, "Toggle inlay hints")
		end

		-- Formatting comes from conform (prettier, ruff, ...). Turn it off in
		-- servers that would fight it, but keep their other features.
		-- Hover in Python comes from the type checker, not ruff.
		if client.name == "ruff" then client.server_capabilities.hoverProvider = false end
		if client.name == "vtsls" or client.name == "ts_ls" or client.name == "html" or client.name == "cssls" or client.name == "jsonls" then
			if vim.fn.executable("prettierd") == 1 or vim.fn.executable("prettier") == 1 then
				client.server_capabilities.documentFormattingProvider = false
				client.server_capabilities.documentRangeFormattingProvider = false
			end
		end
	end,
})

-- `:LspInfo`-style overview of what was picked on this machine.
vim.api.nvim_create_user_command("LspServers", function()
	local lines = resolved and {} or { "(still checking which servers are installed…)" }
	for _, slot in ipairs(servers) do
		each_name(slot, function(name) lines[#lines + 1] = ("%s %s"):format(enabled[name] and "✓" or "·", name) end)
	end
	vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO, { title = "LSP servers (✓ enabled)" })
end, { desc = "Show which language servers are enabled" })
