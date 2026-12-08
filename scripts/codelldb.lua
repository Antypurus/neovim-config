-- Install codelldb (the debug adapter used for C/C++/Rust, see
-- lua/config/debuggers.lua). Run with Neovim's Lua interpreter:
--
--   nvim -l scripts/codelldb.lua                     install the latest release
--   nvim -l scripts/codelldb.lua --version v1.12.3   install a specific release
--   nvim -l scripts/codelldb.lua --from <file.vsix>  install a downloaded vsix (offline boxes)
--   nvim -l scripts/codelldb.lua --dry-run           print what would be downloaded, change nothing
--   nvim -l scripts/codelldb.lua status              show the installed version and check it starts
--   nvim -l scripts/codelldb.lua remove              delete the install
--
-- Installs to <stdpath("data")>/codelldb, where debuggers.lua looks for it, so
-- local.lua needs no `codelldb = ...` entry. Downloads use curl (honours
-- https_proxy). Restart Neovim afterwards: debugger discovery is cached per session.

local function log(s) io.stdout:write(s, "\n") end

local cleanup = {} -- temp dirs to delete if we fail
local function die(s)
	for _, d in ipairs(cleanup) do
		vim.fn.delete(d, "rf")
	end
	io.stderr:write("error: ", s, "\n")
	os.exit(1)
end

local is_win = vim.fn.has("win32") == 1
local is_mac = vim.fn.has("mac") == 1
local exe_name = is_win and "codelldb.exe" or "codelldb"
local dest = vim.fs.joinpath(vim.fn.stdpath("data"), "codelldb")
local adapter = vim.fs.joinpath(dest, "extension", "adapter", exe_name)

-- Arguments ------------------------------------------------------------------
local cmd, flags = "install", {}
do
	local i = 1
	while i <= #arg do
		local a = arg[i]
		if a == "--dry-run" then
			flags["dry-run"] = true
			i = i + 1
		elseif a:match("^%-%-") then
			if not arg[i + 1] then die(a .. " needs a value") end
			flags[a:sub(3)] = arg[i + 1]
			i = i + 2
		else
			cmd = a
			i = i + 1
		end
	end
end

-- Helpers ----------------------------------------------------------------------
local function run(argv, what)
	local r = vim.system(argv, { text = true }):wait()
	if r.code ~= 0 then die(("%s failed (exit %d): %s"):format(what, r.code, vim.trim((r.stderr or "") .. (r.stdout or "")))) end
	return r
end

local function need(exe)
	if vim.fn.executable(exe) == 0 then die(exe .. " not found on PATH") end
end

local function installed_version()
	local f = io.open(vim.fs.joinpath(dest, "extension", "package.json"), "r")
	if not f then return nil end
	local ok, pkg = pcall(vim.json.decode, f:read("*a"))
	f:close()
	return ok and pkg.version or "unknown"
end

--- Release asset name for this machine, e.g. codelldb-win32-x64.vsix.
local function asset()
	local os_name = is_win and "win32" or is_mac and "darwin" or "linux"
	local m = vim.uv.os_uname().machine:lower()
	local arch = (m == "x86_64" or m == "amd64" or m == "x64") and "x64"
		or (m == "arm64" or m == "aarch64") and "arm64"
		or m:match("^armv7") and "armhf"
		or die("unsupported CPU architecture: " .. m)
	return ("codelldb-%s-%s.vsix"):format(os_name, arch)
end

--- A vsix is a zip. bsdtar (Windows 10+, macOS) reads zips; GNU tar does not.
--- On Windows, call System32's bsdtar by path: Git for Windows puts its GNU tar
--- first on PATH in many setups, and that one cannot read zips.
local function extract(zip, into)
	if is_win then
		local tar = vim.fs.joinpath(vim.env.SystemRoot or "C:/Windows", "System32", "tar.exe")
		if not vim.uv.fs_stat(tar) then die("bsdtar not found at " .. tar .. " (needs Windows 10 1803+)") end
		run({ tar, "-xf", zip, "-C", into }, "tar")
	elseif is_mac then
		-- /usr/bin/tar is always bsdtar; plain `tar` may be Homebrew's GNU tar (gnubin on PATH).
		local tar = vim.uv.fs_stat("/usr/bin/tar") and "/usr/bin/tar" or "tar"
		run({ tar, "-xf", zip, "-C", into }, "tar")
	else
		need("unzip")
		run({ "unzip", "-q", zip, "-d", into }, "unzip")
	end
end

--- Start codelldb the way nvim-dap does (as a server) and check it stays up.
--- codelldb has no --version flag (it exits 2 on unknown arguments), and
--- --help returns before liblldb is loaded, so neither would catch a missing
--- DLL or VC++ runtime. A healthy adapter keeps listening; a broken one exits.
local function probe(path)
	local out = {}
	local collect = function(_, d)
		if d then out[#out + 1] = d end
	end
	local ok, proc = pcall(vim.system, { path, "--port", "0" }, { text = true, stdout = collect, stderr = collect })
	if not ok then return false, tostring(proc) end
	local r = proc:wait(2000)
	if r.code == 124 then return true end -- still running at the timeout (wait() then kills it)
	local code = r.code < 0 and r.code + 2 ^ 32 or r.code -- NTSTATUS may come back signed
	local msg = vim.trim(table.concat(out))
	if code == 0xC0000135 then msg = "a DLL is missing (0xC0000135), install the Visual C++ Redistributable. " .. msg end
	return false, ("it exited with code 0x%X: %s"):format(code, msg)
end

-- Commands ---------------------------------------------------------------------
if cmd == "status" then
	local v = installed_version()
	if not v then
		log("codelldb: not installed (" .. dest .. ")")
		os.exit(1)
	end
	local ok, why = probe(adapter)
	log(("codelldb %s at %s"):format(v, adapter))
	log(ok and "  starts: yes" or ("  starts: NO, " .. why))
	os.exit(ok and 0 or 1)
elseif cmd == "remove" then
	if not vim.uv.fs_stat(dest) then
		log("codelldb: not installed")
	else
		vim.fn.delete(dest, "rf")
		log("removed " .. dest)
	end
	os.exit(0)
elseif cmd ~= "install" then
	die("unknown command: " .. cmd .. " (install | status | remove)")
end

-- install ------------------------------------------------------------------------
local vsix = flags.from
if vsix then
	vsix = vim.fs.normalize(vim.fn.fnamemodify(vsix, ":p"))
	if not vim.uv.fs_stat(vsix) then die("no such file: " .. vsix) end
end

local url
if not vsix then
	local tag = flags.version
	if tag and not tag:match("^v") then tag = "v" .. tag end
	url = tag and ("https://github.com/vadimcn/codelldb/releases/download/%s/%s"):format(tag, asset())
		or ("https://github.com/vadimcn/codelldb/releases/latest/download/%s"):format(asset())
end

if flags["dry-run"] then
	log("would " .. (url and ("download " .. url) or ("use " .. vsix)))
	log("would install to " .. dest)
	os.exit(0)
end

-- Work next to the install so the final renames never cross drives. Both dirs
-- are removed on any failure, and the old install is only replaced at the end.
local tmp, new_dest = dest .. ".tmp", dest .. ".new"
vim.fn.delete(tmp, "rf")
vim.fn.delete(new_dest, "rf")
cleanup = { tmp, new_dest }
vim.fn.mkdir(tmp, "p")

if url then
	need("curl")
	vsix = vim.fs.joinpath(tmp, asset())
	log("downloading " .. url)
	run({ "curl", "-fL", "--retry", "2", "-o", vsix, url }, "download")
end

local staging = vim.fs.joinpath(tmp, "x")
vim.fn.mkdir(staging, "p")
log("extracting")
extract(vsix, staging)
local new_ext = vim.fs.joinpath(staging, "extension")
if not vim.uv.fs_stat(new_ext) then die("not a codelldb vsix (no extension/ folder): " .. vsix) end

vim.fn.mkdir(new_dest, "p")
local ok, err = vim.uv.fs_rename(new_ext, vim.fs.joinpath(new_dest, "extension"))
if not ok then die("could not move extracted files: " .. tostring(err)) end

-- Zips may not keep the exec bit: restore it for the adapter and the bundled
-- lldb (macOS needs lldb/bin/debugserver executable, or every launch fails).
-- Separate globs: brace patterns are not expanded the same on every platform.
if not is_win then
	for _, dir in ipairs({ "adapter", "lldb/bin" }) do
		for _, b in ipairs(vim.fn.glob(vim.fs.joinpath(new_dest, "extension", dir, "*"), false, true)) do
			if vim.fn.isdirectory(b) == 0 then vim.uv.fs_chmod(b, tonumber("755", 8)) end
		end
	end
end

log("checking it starts")
local works, why = probe(vim.fs.joinpath(new_dest, "extension", "adapter", exe_name))
if not works then die("the new codelldb does not start: " .. why .. "\nOld install left untouched.") end

vim.fn.delete(dest, "rf")
if not vim.uv.fs_rename(new_dest, dest) then
	cleanup = { tmp } -- keep .new: it is the only good copy now
	die(("could not move %s to %s (is a debug session running?). Rename it by hand."):format(new_dest, dest))
end
vim.fn.delete(tmp, "rf")

log(("installed codelldb %s to %s"):format(installed_version() or "?", adapter))
log("Restart Neovim to pick it up.")
