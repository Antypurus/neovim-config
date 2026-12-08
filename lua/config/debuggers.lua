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
local broken = {} -- path -> reason, for the "nothing usable" message

--- Start the binary once to make sure it can run at all. On Windows, LLVM's
--- lldb/lldb-dap is often on PATH but dies at load time because a DLL it was
--- built against (usually a specific python3xx.dll) is missing: exit code
--- 0xC0000135. `--help` because every lldb-dap/lldb-vscode and codelldb knows
--- it (`--version` does not exist in codelldb or older lldb-dap). Only
--- loader-level failures count as broken, never an ordinary non-zero exit, so
--- macOS/Linux behave as before: anything that starts is accepted.
local function runs(path)
	if not path or vim.fn.executable(path) == 0 then return false end
	-- The probe blocks (~25 ms per binary) and only Windows has the DLL problem:
	-- elsewhere, executable is enough, as before.
	if not is_win then return true end
	local ok, r = pcall(function() return vim.system({ path, "--help" }, { text = true }):wait(5000) end)
	if not ok then
		broken[path] = tostring(r)
		return false
	end
	local code = r.code
	if code < 0 then code = code + 2 ^ 32 end -- NTSTATUS may come back signed
	if is_win and code >= 0xC0000000 then
		broken[path] = code == 0xC0000135 and "missing DLL (0xC0000135), likely python3xx.dll for LLVM's lldb"
			or ("crashed on start (0x%X)"):format(code)
		return false
	end
	return true
end

--- codelldb is usually unpacked from the VS Code extension rather than put on PATH.
local function codelldb_candidates()
	local name = is_win and "codelldb.exe" or "codelldb"
	local list = vim.tbl_filter(function(p) return p ~= false end, { require("config.machine").codelldb or false, exe("codelldb") or false })
	local roots = { vim.fs.joinpath(vim.fn.stdpath("data"), "codelldb") }
	if is_win and vim.env.LOCALAPPDATA then table.insert(roots, vim.fs.joinpath(vim.env.LOCALAPPDATA, "codelldb")) end
	for _, root in ipairs(roots) do
		table.insert(list, vim.fs.joinpath(root, "extension", "adapter", name))
		table.insert(list, vim.fs.joinpath(root, "adapter", name))
	end
	-- Installed VS Code / VSCodium / Cursor extension, newest version first
	-- (compared as versions: a plain string sort puts 1.9 after 1.10).
	local ext = vim.fn.glob(vim.fs.joinpath(vim.fn.expand("~"), ".*", "extensions", "vadimcn.vscode-lldb-*", "adapter", name), false, true)
	local ver = function(p)
		local ok, v = pcall(vim.version.parse, p:match("vscode%-lldb%-(%d+%.%d+%.%d+)") or "")
		return ok and v or vim.version.parse("0.0.0")
	end
	table.sort(ext, function(a, b) return ver(a) > ver(b) end)
	vim.list_extend(list, ext)
	return list
end

function M.codelldb()
	if cache.codelldb == nil then
		cache.codelldb = false
		for _, p in ipairs(codelldb_candidates()) do
			if runs(p) then
				cache.codelldb = p
				break
			end
		end
	end
	return cache.codelldb or nil
end

function M.lldb_dap()
	if cache.lldb == nil then
		cache.lldb = false
		local list = vim.tbl_filter(function(p) return p ~= false end, { exe("lldb-dap") or false, exe("lldb-vscode") or false })
		if vim.fn.has("mac") == 1 then
			local r = vim.system({ "xcrun", "-f", "lldb-dap" }, { text = true }):wait()
			if r.code == 0 and vim.trim(r.stdout) ~= "" then table.insert(list, vim.trim(r.stdout)) end
		end
		for _, p in ipairs(list) do
			if runs(p) then
				cache.lldb = p
				break
			end
		end
	end
	return cache.lldb or nil
end

--- Explain, once per session, why no native debugger is available.
local warned = false
local function warn_none()
	if warned then return end
	warned = true
	local lines = { "No working native debugger (codelldb / lldb-dap) found." }
	for p, why in pairs(broken) do
		lines[#lines + 1] = ("  %s: %s"):format(p, why)
	end
	lines[#lines + 1] = "Fix: run `nvim -l scripts/codelldb.lua` in the config dir, then restart Neovim."
	vim.notify(table.concat(lines, "\n"), vim.log.levels.WARN)
end

--- Library dirs that build scripts asked for (`cargo:rustc-link-search=...`)
--- and that live inside the cargo target dir. `cargo run` puts exactly these on
--- PATH / (DY)LD_LIBRARY_PATH; debug launches don't, so a crate that downloads
--- or builds a shared library (e.g. libduckdb-sys -> duckdb.dll) fails to start
--- under the debugger (Windows: "Process prematurely exited with c0000135";
--- macOS: dyld "Library not loaded"; Linux: "cannot open shared object file").
---@param program string path of the binary being debugged
---@return string[]
function M.cargo_lib_dirs(program)
	local norm = function(p) return (vim.fs.normalize(p):gsub("/+$", "")) end
	local key = function(p) return is_win and p:lower() or p end
	local profile = norm(vim.fs.dirname(program))
	local base = vim.fs.basename(profile)
	if base == "deps" or base == "examples" then profile = vim.fs.dirname(profile) end
	if not vim.uv.fs_stat(vim.fs.joinpath(profile, "build")) then return {} end

	-- Target dir root: cargo marks it with CACHEDIR.TAG (also covers target/<triple>/debug).
	local root = vim.fs.root(profile, "CACHEDIR.TAG") or vim.fs.dirname(profile)
	local root_key = key(norm(root)) .. "/"

	-- build/ keeps outputs of older builds too: read the newest first, so a
	-- stale copy of a library never comes ahead of the current one on PATH.
	local outputs = vim.fn.glob(vim.fs.joinpath(profile, "build", "*", "output"), false, true)
	local mtime = {}
	for _, o in ipairs(outputs) do
		local st = vim.uv.fs_stat(o)
		mtime[o] = st and (st.mtime.sec + st.mtime.nsec / 1e9) or 0
	end
	table.sort(outputs, function(a, b) return mtime[a] > mtime[b] end)

	local dirs, seen = {}, {}
	for _, out in ipairs(outputs) do
		local f = io.open(out, "r")
		if f then
			for line in f:lines() do
				local p = line:match("^cargo::?rustc%-link%-search=(.+)$")
				if p then
					p = norm(vim.trim(p:gsub("^%a+=", "", 1)))
					local k = key(p)
					if not seen[k] and (k .. "/"):sub(1, #root_key) == root_key and vim.uv.fs_stat(p) then
						seen[k] = true
						dirs[#dirs + 1] = is_win and p:gsub("/", "\\") or p
					end
				end
			end
			f:close()
		end
	end
	return dirs
end

--- nvim-dap on_config hook: add cargo_lib_dirs() to the debuggee's library
--- search path, on top of whatever env the config (e.g. rustaceanvim) set.
---
--- Windows: codelldb passes its inherited environment through and adds a
--- launch-config entry whose name differs only in case as a separate variable.
--- Neovim started from PowerShell/Explorer inherits `Path`; rustaceanvim sends
--- `PATH`; the debuggee then gets both and Windows uses the original `Path`, so
--- every added dir is dropped. Fold all spellings into one entry named exactly
--- like Neovim's own variable. vim.uv.os_environ() keeps the real spelling;
--- vim.fn.environ() always reports `PATH`, so it can't be used for this.
function M.add_cargo_lib_dirs(config)
	if config.request ~= "launch" then return config end
	local dirs = {}
	if type(config.program) == "string" then
		local ok, d = pcall(M.cargo_lib_dirs, config.program)
		if ok then dirs = d end
	end
	if #dirs == 0 and not (is_win and type(config.env) == "table") then return config end

	-- Same variables as `cargo run`. macOS: the FALLBACK path, which dyld only
	-- searches after the paths a binary names itself. DYLD_LIBRARY_PATH would put
	-- a build script's private libz/libiconv/... ahead of the system's copies for
	-- every framework the program loads.
	local is_mac = vim.fn.has("mac") == 1
	local var = is_win and "PATH" or is_mac and "DYLD_FALLBACK_LIBRARY_PATH" or "LD_LIBRARY_PATH"
	local sep = is_win and ";" or ":"
	local same = function(k) return is_win and k:upper() == var or k == var end
	local name = var
	if is_win then
		for k in pairs(vim.uv.os_environ()) do
			if k:upper() == "PATH" then
				name = k
				break
			end
		end
	end

	config = vim.deepcopy(config)
	local env = type(config.env) == "table" and config.env or {}
	local is_list = vim.islist(env) and #env > 0 -- lldb-dap style { "KEY=value" }, else codelldb { KEY = value }
	local existing
	if is_list then
		local keep = {}
		for _, kv in ipairs(env) do
			local k, v = kv:match("^([^=]+)=(.*)$")
			if k and same(k) then
				existing = existing or v
			else
				keep[#keep + 1] = kv
			end
		end
		env = keep
	else
		for _, k in ipairs(vim.tbl_keys(env)) do
			if same(k) then
				existing = existing or env[k]
				env[k] = nil
			end
		end
	end
	existing = existing or vim.env[var] or ""
	-- Setting DYLD_FALLBACK_LIBRARY_PATH replaces dyld's built-in fallback, so
	-- keep it, as cargo does.
	if is_mac and existing == "" then existing = vim.fs.joinpath(vim.env.HOME or "~", "lib") .. ":/usr/local/lib:/usr/lib" end
	local parts = vim.list_extend(vim.deepcopy(dirs), existing ~= "" and { existing } or {})
	local value = table.concat(parts, sep) -- no empty entry: on Unix it means "current directory"
	if is_list then
		table.insert(env, name .. "=" .. value)
	else
		env[name] = value
	end
	config.env = env
	return config
end

--- Register on_config hooks. Called by every path that starts a session:
--- debug.lua's setup (<F5>) and rust_adapter() (rustaceanvim). Idempotent.
function M.install_hooks()
	local ok, dap = pcall(require, "dap")
	if ok then dap.listeners.on_config["config.cargo-lib-dirs"] = M.add_cargo_lib_dirs end
end

--- nvim-dap adapter definitions, by name.
function M.adapters()
	M.install_hooks()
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
	warn_none()
end

--- Adapter in rustaceanvim's format (false = none found).
function M.rust_adapter()
	local a = M.adapters()
	if a.codelldb then
		return { type = "server", host = "127.0.0.1", port = "${port}", executable = a.codelldb.executable }
	end
	if a.lldb then return { type = "executable", command = a.lldb.command, name = "lldb" } end
	warn_none()
	return false
end

-- After :ConfigReload, nvim-dap is already loaded and rustaceanvim has cached
-- its adapter, so rust_adapter() (and with it install_hooks) won't run again.
-- Re-register here so the reloaded hook is the one in use.
if package.loaded["dap"] then M.install_hooks() end

return M
