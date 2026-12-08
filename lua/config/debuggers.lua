-- Finds native debug adapters once (on first use), for both the C/C++ setup
-- (config/plugins/debug.lua) and Rust (rustaceanvim, config/plugins/rust.lua).
--   codelldb  preferred (best Rust/C++ pretty-printing). PATH or `codelldb` in local.lua
--   lldb-dap  ships with LLVM, and with Xcode on macOS (found via `xcrun`, not on PATH)
-- Nothing here runs at startup. `xcrun` is only called when a debug session is set up.
local M = {}

local is_win = vim.fn.has("win32") == 1

local function exe(name)
	local p = vim.fn.exepath(name)
	return p ~= "" and p or nil
end
M.exe = exe

local cache = {}

function M.codelldb()
	if cache.codelldb == nil then cache.codelldb = require("config.machine").codelldb or exe("codelldb") or false end
	return cache.codelldb or nil
end

function M.lldb_dap()
	if cache.lldb == nil then
		local p = exe("lldb-dap") or exe("lldb-vscode")
		if not p and vim.fn.has("mac") == 1 then
			local r = vim.system({ "xcrun", "-f", "lldb-dap" }, { text = true }):wait()
			if r.code == 0 and vim.trim(r.stdout) ~= "" then p = vim.trim(r.stdout) end
		end
		cache.lldb = p or false
	end
	return cache.lldb or nil
end

--- nvim-dap adapter definitions, by name.
function M.adapters()
	local out = {}
	local codelldb = M.codelldb()
	if codelldb then
		out.codelldb = {
			type = "server",
			port = "${port}",
			executable = { command = codelldb, args = { "--port", "${port}" }, detached = not is_win },
		}
	end
	local lldb = M.lldb_dap()
	if lldb then out.lldb = { type = "executable", command = lldb, name = "lldb" } end
	return out
end

--- Name of the native adapter to use ("codelldb" | "lldb"), or nil.
function M.native()
	if M.codelldb() then return "codelldb" end
	if M.lldb_dap() then return "lldb" end
end

--- Adapter in rustaceanvim's format (false = none found).
function M.rust_adapter()
	local a = M.adapters()
	if a.codelldb then
		return { type = "server", host = "127.0.0.1", port = "${port}", executable = a.codelldb.executable }
	end
	if a.lldb then return { type = "executable", command = a.lldb.command, name = "lldb" } end
	return false
end

return M
