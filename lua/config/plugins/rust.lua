-- rustaceanvim owns rust-analyzer: it starts the server itself (do NOT
-- vim.lsp.enable rust_analyzer as well). It also adds :RustLsp
-- runnables/debuggables/expandMacro/explainError/... and loads on its own when
-- a Rust file opens.
if not require("config.pack").has("rustaceanvim") then return end

-- rustup installs a `rust-analyzer` shim even when the component is missing.
-- It is executable but exits right away, which shows up as a crash on every
-- Rust file. Probe it once per session (first Rust buffer only, a few ms). If
-- it is broken, explain the fix instead of starting a dead server.
local function rust_analyzer_ok()
	if _G.__cfg_ra_ok then return true end -- only success is cached, so `:e` retries after a fix
	local exe = vim.fn.exepath("rust-analyzer")
	local r = exe ~= "" and vim.system({ exe, "--version" }, { text = true }):wait(5000) or nil
	_G.__cfg_ra_ok = r ~= nil and r.code == 0
	if not _G.__cfg_ra_ok and not _G.__cfg_ra_warned then
		_G.__cfg_ra_warned = true
		local why = exe == "" and "not found on PATH" or vim.trim((r and (r.stderr ~= "" and r.stderr or r.stdout)) or "")
		local fix = (why:find("Unknown binary") or why:find("rustup")) and "rustup component add rust-analyzer"
			or "install rust-analyzer and put it on PATH"
		vim.schedule(function()
			vim.notify(("rust-analyzer unavailable: %s\nFix: %s, then :e"):format(why, fix), vim.log.levels.WARN)
		end)
	end
	return _G.__cfg_ra_ok
end

vim.g.rustaceanvim = {
	-- Same debugger discovery as C/C++ (config/debuggers.lua). rustaceanvim
	-- alone only checks PATH/mason, so it misses Xcode's lldb-dap on macOS.
	-- Evaluated lazily, only when a debug session is set up.
	dap = {
		adapter = function() return require("config.debuggers").rust_adapter() end,
		-- Launch the program directly under the debugger, as for C/C++.
		-- rustaceanvim's default for lldb-dap ("integratedTerminal") makes lldb
		-- attach to a separately started process, which times out with Xcode's
		-- lldb-dap. Program output goes to the debug console (dap-view).
		-- Exception: codelldb on Windows does not forward the program's stdout in
		-- "internalConsole" mode (only its own messages arrive), so there it runs
		-- in an integrated terminal: a Neovim terminal buffer that dap-view shows
		-- and that keeps the output after the program exits.
		configuration = function()
			local native = require("config.debuggers").native()
			if not native then return false end
			local win_codelldb = native == "codelldb" and vim.fn.has("win32") == 1
			return {
				name = "Rust debug client",
				type = native,
				request = "launch",
				stopOnEntry = false,
				console = win_codelldb and "integratedTerminal" or "internalConsole",
				sourceLanguages = native == "codelldb" and { "rust" } or nil,
			}
		end,
	},
	server = {
		auto_attach = function(buf)
			if vim.bo[buf].buftype ~= "" or vim.api.nvim_buf_get_name(buf) == "" then return false end
			return rust_analyzer_ok()
		end,
		default_settings = {
			["rust-analyzer"] = {
				cargo = { allFeatures = true },
				check = { command = "clippy" },
				procMacro = { enable = true },
			},
		},
		on_attach = function(_, buf)
			local m = function(lhs, cmd, desc)
				vim.keymap.set("n", lhs, function() vim.cmd.RustLsp(cmd) end, { buffer = buf, desc = desc })
			end
			m("<leader>cR", "runnables", "Rust runnables")
			m("<leader>cD", "debuggables", "Rust debuggables")
			m("<leader>cT", "testables", "Rust tests")
			m("<leader>cm", "expandMacro", "Expand macro")
			m("<leader>ce", "explainError", "Explain error")
			m("<leader>cC", "openCargo", "Open Cargo.toml")
			m("<leader>co", "openDocs", "Open docs.rs")
			m("K", { "hover", "actions" }, "Hover (with actions)")
		end,
	},
}
