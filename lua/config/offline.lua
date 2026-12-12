-- Offline plugin/parser tooling. Used from two places:
--   * inside Neovim (online mode): write_manifest() after vim.pack changes
--   * scripts/offline.lua (`nvim -l`): urls / fetch / install / status
--
-- pack-manifest.json (committed) pins every download to an exact revision:
--   plugins: GitHub source archive at the nvim-pack-lock.json revision
--   parsers: tree-sitter grammar archives at nvim-treesitter's pinned revisions
--   blink:   release tag for the prebuilt fuzzy-matcher library
-- The offline box needs only this file, `tar`, and a C compiler. Git is not
-- required.

local M = {}

local fs = vim.fs
local uv = vim.uv

local function config_root() return M.root or vim.fn.stdpath("config") end
local function data_site() return fs.joinpath(vim.fn.stdpath("data"), "site") end

local function read_file(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local s = f:read("*a")
	f:close()
	return s
end

local function write_file(path, s)
	vim.fn.mkdir(fs.dirname(path), "p")
	local f = assert(io.open(path, "wb"))
	f:write(s)
	f:close()
end

local function sh(cmd, opts)
	local r = vim.system(cmd, vim.tbl_extend("force", { text = true }, opts or {})):wait()
	if r.code ~= 0 then
		error(("command failed (%d): %s\n%s%s"):format(r.code, table.concat(cmd, " "), r.stdout or "", r.stderr or ""), 0)
	end
	return r.stdout
end

--- "https://github.com/owner/repo(.git)" -> owner, repo
local function gh_parts(url)
	local owner, repo = url:gsub("%.git$", ""):match("^https://github%.com/([^/]+)/([^/]+)/?$")
	if not owner then error("only GitHub sources are supported for offline archives: " .. url, 0) end
	return owner, repo
end

local function archive_url(src, rev)
	local owner, repo = gh_parts(src)
	return ("https://github.com/%s/%s/archive/%s.tar.gz"):format(owner, repo, rev)
end

--- Name of the top-level dir inside a GitHub source archive ("repo-<rev>", with a leading "v" stripped from tags).
local function archive_dir(src, rev)
	local _, repo = gh_parts(src)
	return repo .. "-" .. rev:gsub("^v(%d)", "%1")
end

---------------------------------------------------------------------------
-- Manifest (generated on the online machine)
---------------------------------------------------------------------------
function M.manifest_path() return fs.joinpath(config_root(), "pack-manifest.json") end

local function load_spec()
	package.loaded["config.plugins.spec"] = nil
	return require("config.plugins.spec")
end

--- Resolve the parser list (+ `requires` closure) against nvim-treesitter's table.
local function resolve_parsers(ts_dir, wanted)
	local ok, tbl = pcall(dofile, fs.joinpath(ts_dir, "lua", "nvim-treesitter", "parsers.lua"))
	if not ok then return nil, "cannot read nvim-treesitter parsers.lua: " .. tostring(tbl) end
	local out, seen = {}, {}
	local function add(lang)
		if seen[lang] then return end
		seen[lang] = true
		local p = tbl[lang]
		if not p then
			io.stderr:write(("warning: unknown parser '%s'\n"):format(lang))
			return
		end
		for _, dep in ipairs(p.requires or {}) do
			add(dep)
		end
		local info = p.install_info
		local entry = { lang = lang }
		if info then -- (no install_info = queries-only "parser" such as html_tags)
			entry.src = info.url
			entry.rev = info.revision
			entry.location = info.location
			entry.generate = info.generate or nil
			entry.url = archive_url(info.url, info.revision)
			entry.dir = archive_dir(info.url, info.revision)
		end
		out[#out + 1] = entry
	end
	for _, l in ipairs(wanted) do
		add(l)
	end
	return out
end

function M.build_manifest()
	local spec = load_spec()
	local raw = read_file(fs.joinpath(config_root(), "nvim-pack-lock.json"))
	if not raw then error("nvim-pack-lock.json missing (start nvim online first)", 0) end
	local lock = vim.json.decode(raw)
	local name_of = function(s) return s.name or s.src:gsub("%.git$", ""):match("([^/]+)$") end

	local m = { nvim = tostring(vim.version()), plugins = {}, parsers = {} }
	local all = vim.list_extend(vim.list_extend({}, spec.plugins), spec.themes or {})
	for _, s in ipairs(all) do
		local name = name_of(s)
		local l = lock.plugins[name]
		if not l then error("plugin not in lockfile yet (restart nvim online): " .. name, 0) end
		m.plugins[#m.plugins + 1] = {
			name = name,
			src = l.src,
			rev = l.rev,
			url = archive_url(l.src, l.rev),
			dir = archive_dir(l.src, l.rev),
		}
		if name == "blink.cmp" and type(s.version) == "string" and s.version:match("^v%d") then
			m.blink = { tag = s.version, base = ("https://github.com/saghen/blink.cmp/releases/download/%s/"):format(s.version) }
		end
	end

	local ts_dir = fs.joinpath(data_site(), "pack", "core", "opt", "nvim-treesitter")
	local parsers, err = resolve_parsers(ts_dir, spec.parsers)
	if not parsers then error(err, 0) end
	m.parsers = parsers
	m.tools = vim.deepcopy(spec.tools or {})
	return m
end

--- Encode with stable key order and one entry per line so git diffs stay readable.
local function encode(m)
	local lines = { "{" }
	local function obj(t, keys)
		local parts = {}
		for _, k in ipairs(keys) do
			if t[k] ~= nil then parts[#parts + 1] = ("%s: %s"):format(vim.json.encode(k), vim.json.encode(t[k])) end
		end
		return "{ " .. table.concat(parts, ", ") .. " }"
	end
	local function list(key, items, keys, last)
		lines[#lines + 1] = ('  "%s": ['):format(key)
		for i, it in ipairs(items) do
			lines[#lines + 1] = "    " .. obj(it, keys) .. (i < #items and "," or "")
		end
		lines[#lines + 1] = "  ]" .. (last and "" or ",")
	end
	lines[#lines + 1] = ('  "nvim": %s,'):format(vim.json.encode(m.nvim))
	if m.blink then lines[#lines + 1] = ('  "blink": %s,'):format(obj(m.blink, { "tag", "base" })) end
	list("plugins", m.plugins, { "name", "src", "rev", "url", "dir" })
	if m.tools and #m.tools > 0 then list("tools", m.tools, { "name", "version", "url", "os", "arch", "ext", "unavailable" }) end
	list("parsers", m.parsers, { "lang", "src", "rev", "location", "generate", "url", "dir" }, true)
	lines[#lines + 1] = "}"
	return table.concat(lines, "\n") .. "\n"
end

function M.write_manifest()
	local s = encode(M.build_manifest())
	if read_file(M.manifest_path()) ~= s then write_file(M.manifest_path(), s) end
	return M.manifest_path()
end

function M.read_manifest()
	local s = read_file(M.manifest_path())
	if not s then error("pack-manifest.json not found. Generate it online: nvim -l scripts/offline.lua manifest", 0) end
	return vim.json.decode(s)
end

---------------------------------------------------------------------------
-- Downloads
---------------------------------------------------------------------------
local lib_ext = ({ OSX = ".dylib", Windows = ".dll" })[jit.os] or ".so"

--- Best guess of the blink.cmp release triple for *this* machine.
function M.detect_triple()
	local os, arch = jit.os:lower(), jit.arch
	local a = ({ x64 = "x86_64", arm64 = "aarch64" })[arch]
	if not a then return nil end
	if os == "osx" then return a .. "-apple-darwin" end
	if os == "windows" then return a .. "-pc-windows-msvc" end
	if os == "linux" then
		local r = vim.system({ "ldd", "--version" }, { text = true }):wait()
		local libc = ((r.stdout or "") .. (r.stderr or "")):lower():find("musl") and "musl" or "gnu"
		return ("%s-unknown-linux-%s"):format(a, libc)
	end
end

--- All downloads as { file = <suggested filename>, url = ... }, deduplicated.
--- Release-asset URL of a tool for a blink-style triple (x86_64-unknown-linux-gnu ...),
--- and the file name to save it as. The name always starts with
--- "<tool>_<version>_", which is how `install` finds it. nil when the tool has
--- no build for that platform (`unavailable` in config/plugins/spec.lua).
local function tool_asset(tool, triple)
	local os = triple:find("darwin") and "darwin" or triple:find("windows") and "windows" or "linux"
	local arch = triple:match("^aarch64") and "arm64" or "x86_64"
	if vim.tbl_contains(tool.unavailable or {}, os .. "_" .. arch) then return nil end
	local ext = tool.ext or (os == "windows" and "zip" or "tar.gz")
	local url = tool.url:gsub("{(%w+)}", {
		version = tool.version,
		os = (tool.os or {})[os] or os,
		arch = (tool.arch or {})[arch] or arch,
		ext = ext,
	})
	local file = url:match("([^/]+)$")
	local prefix = tool.name .. "_" .. tool.version .. "_"
	if file:sub(1, #prefix) ~= prefix then file = prefix .. file end
	return url, file
end

function M.downloads(m, triple)
	local out, seen = {}, {}
	local function add(file, url)
		if url and not seen[url] then
			seen[url] = true
			out[#out + 1] = { file = file, url = url }
		end
	end
	for _, p in ipairs(m.plugins) do
		add(p.dir .. ".tar.gz", p.url)
	end
	for _, p in ipairs(m.parsers) do
		if p.url then add(p.dir .. ".tar.gz", p.url) end
	end
	if m.blink and triple and triple ~= "none" then
		local ext = triple:find("darwin") and ".dylib" or triple:find("windows") and ".dll" or ".so"
		add(triple .. ext, m.blink.base .. triple .. ext)
	end
	for _, tool in ipairs(m.tools or {}) do
		if triple and triple ~= "none" then
			local url, file = tool_asset(tool, triple)
			if url then add(file, url) end
		end
	end
	return out
end

function M.fetch(m, dir, triple, log)
	vim.fn.mkdir(dir, "p")
	local failed = {}
	for _, d in ipairs(M.downloads(m, triple)) do
		local dest = fs.joinpath(dir, d.file)
		if uv.fs_stat(dest) then
			log("have   " .. d.file)
		else
			log("fetch  " .. d.url)
			-- curl honours https_proxy/HTTPS_PROXY/ALL_PROXY from the environment.
			local r = vim.system({ "curl", "-fsSL", "--retry", "2", "-o", dest .. ".part", d.url }):wait()
			if r.code == 0 then
				uv.fs_rename(dest .. ".part", dest)
			else
				os.remove(dest .. ".part")
				failed[#failed + 1] = d.url
				log("  FAILED (" .. r.code .. ")")
			end
		end
	end
	return failed
end

---------------------------------------------------------------------------
-- Install (offline machine)
---------------------------------------------------------------------------
local is_win = jit.os == "Windows"
local is_mac = jit.os == "OSX"

local function rm_rf(path)
	if uv.fs_lstat(path) then vim.fn.delete(path, "rf") end
end

--- Recursive copy in pure Lua (no `cp`/`robocopy`, so it works on every OS).
--- Symlinks are resolved and their targets copied.
local function copy_tree(from, to)
	vim.fn.mkdir(to, "p")
	for name, kind in fs.dir(from) do
		local s, d = fs.joinpath(from, name), fs.joinpath(to, name)
		if kind == "link" then
			local real = uv.fs_realpath(s)
			local st = real and uv.fs_stat(real)
			if st then
				if st.type == "directory" then
					copy_tree(real, d)
				else
					assert(uv.fs_copyfile(real, d))
				end
			end
		elseif kind == "directory" then
			copy_tree(s, d)
		else
			assert(uv.fs_copyfile(s, d))
		end
	end
end

local function copy_dir(from, to)
	rm_rf(to)
	vim.fn.mkdir(fs.dirname(to), "p")
	copy_tree(from, to)
end

--- Move a file into place atomically when possible (same volume), else copy.
local function move_file(from, to)
	vim.fn.mkdir(fs.dirname(to), "p")
	if not uv.fs_rename(from, to) then
		assert(uv.fs_copyfile(from, to .. ".tmp"))
		os.remove(to)
		assert(uv.fs_rename(to .. ".tmp", to))
	end
end

--- Extract a .tar.gz/.tgz/.zip. On Windows 10+ and macOS, `tar` is bsdtar and
--- reads zip too. On Linux, zip needs `unzip` (GNU tar can't read zip).
local function extract(path, out)
	if path:match("%.zip$") and not (is_win or is_mac) then
		if vim.fn.executable("unzip") == 1 then return sh({ "unzip", "-q", path, "-d", out }) end
		if vim.fn.executable("bsdtar") == 1 then return sh({ "bsdtar", "-xf", path, "-C", out }) end
		error("need `unzip` for .zip archives (or download the .tar.gz)", 0)
	end
	return sh({ "tar", path:match("%.zip$") and "-xf" or "-xzf", path, "-C", out })
end

--- Extract every archive in `dir` into `stage`. Returns map: top-level dir name -> path.
--- Plain directories in `dir` (already extracted, or git clones) are used as-is.
local function index_sources(dir, stage, log)
	local found = {}
	for name, kind in fs.dir(dir) do
		local path = fs.joinpath(dir, name)
		if kind == "directory" then
			found[name] = path
		elseif name:match("%.tar%.gz$") or name:match("%.tgz$") or name:match("%.zip$") then
			local out = fs.joinpath(stage, name)
			vim.fn.mkdir(out, "p")
			local ok, err = pcall(extract, path, out)
			if ok then
				for top, k in fs.dir(out) do
					if k == "directory" then found[top] = fs.joinpath(out, top) end
				end
			else
				log("skip   " .. name .. ": " .. err)
			end
		end
	end
	return found
end

--- Find a C compiler. $CC wins (may contain spaces, e.g. "zig cc").
--- Returns { cmd = {...}, msvc = bool } or nil.
local compiler_cache
function M.find_compiler()
	if compiler_cache ~= nil then return compiler_cache or nil end
	local candidates = {}
	if os.getenv("CC") and os.getenv("CC") ~= "" then candidates[1] = vim.split(os.getenv("CC"), " +", { trimempty = true }) end
	if is_win then
		vim.list_extend(candidates, { { "cl" }, { "clang" }, { "gcc" }, { "zig", "cc" } })
	else
		vim.list_extend(candidates, { { "cc" }, { "clang" }, { "gcc" }, { "zig", "cc" } })
	end
	for _, c in ipairs(candidates) do
		if vim.fn.executable(c[1]) == 1 then
			compiler_cache = { cmd = c, msvc = vim.fs.basename(c[1]):lower():gsub("%.exe$", "") == "cl" }
			return compiler_cache
		end
	end
	compiler_cache = false
	return nil
end

local function compile_parser(p, root, site, stage)
	local src_root = p.location and fs.joinpath(root, p.location) or root
	local src = fs.joinpath(src_root, "src")
	if p.generate or not uv.fs_stat(fs.joinpath(src, "parser.c")) then
		if vim.fn.executable("tree-sitter") == 0 then
			return false, "needs `tree-sitter generate` but the tree-sitter CLI is not installed"
		end
		sh({ "tree-sitter", "generate" }, { cwd = src_root })
	end

	local cc = M.find_compiler()
	if not cc then
		return false, is_win and "no C compiler found (install LLVM/clang, zig, or run from a VS Developer prompt for cl)"
			or "no C compiler found (cc/clang/gcc/zig); set $CC"
	end

	local files = { fs.joinpath(src, "parser.c") }
	local cxx = false
	for _, s in ipairs({ "scanner.c", "scanner.cc" }) do
		local f = fs.joinpath(src, s)
		if uv.fs_stat(f) then
			files[#files + 1] = f
			cxx = cxx or s == "scanner.cc"
		end
	end

	-- Build in a scratch dir (MSVC drops .obj/.lib/.exp next to the output).
	local work = fs.joinpath(stage, "build-" .. p.lang)
	vim.fn.mkdir(work, "p")
	local built = fs.joinpath(work, p.lang .. (is_win and ".dll" or ".so"))
	local cmd = vim.deepcopy(cc.cmd)
	if cc.msvc then
		vim.list_extend(cmd, { "/nologo", "/O2", "/LD", "/utf-8", "/I", src })
		vim.list_extend(cmd, files)
		vim.list_extend(cmd, { "/Fe:" .. built })
	else
		if cxx then -- old grammars with a C++ scanner: use the matching C++ driver
			local drv = { cc = "c++", gcc = "g++", clang = "clang++" }
			cmd[#cmd] = drv[cmd[#cmd]] or (cmd[#cmd] == "cc" and "c++") or cmd[#cmd]
			if cmd[1] == "zig" then cmd[2] = "c++" end
		else
			table.insert(cmd, "-std=c11")
		end
		vim.list_extend(cmd, { "-O2", "-shared", "-I", src, "-o", built })
		if not is_win then table.insert(cmd, "-fPIC") end
		vim.list_extend(cmd, files)
	end
	local ok, err = pcall(sh, cmd, { cwd = work })
	if not ok then return false, err end

	-- Neovim finds parsers by name (`parser/<lang>.*`), so `.so` works on every OS.
	-- That matches nvim-treesitter.
	move_file(built, fs.joinpath(site, "parser", p.lang .. ".so"))
	return true
end

---@param opts { dir: string, pack_dir: string, log: fun(s: string) }
--- Tools: unpack release archives named "<tool>_<version>_*" from `dir` into
--- stdpath("data")/bin (on PATH, see config/options.lua). Returns problems.
function M.install_tools(m, dir, stage, log)
	local problems = {}
	local bin_dir = fs.joinpath(vim.fn.stdpath("data"), "bin")
	for _, tool in ipairs(m.tools or {}) do
		local exe = tool.name .. (is_win and ".exe" or "")
		local archive
		for name in fs.dir(dir) do
			if name:find(tool.name .. "_" .. tool.version .. "_", 1, true) == 1 then archive = fs.joinpath(dir, name) end
		end
		if archive then
			local out = fs.joinpath(stage, "tool-" .. tool.name)
			vim.fn.mkdir(out, "p")
			local ok, err = pcall(extract, archive, out)
			local found
			if ok then
				for name, kind in fs.dir(out, { depth = 3 }) do
					if kind == "file" and vim.fs.basename(name) == exe then found = fs.joinpath(out, name) end
				end
			end
			if found then
				vim.fn.mkdir(bin_dir, "p")
				move_file(found, fs.joinpath(bin_dir, exe))
				if not is_win then uv.fs_chmod(fs.joinpath(bin_dir, exe), tonumber("755", 8)) end
				write_file(fs.joinpath(bin_dir, "." .. tool.name .. ".version"), tool.version)
				log(("tool   %-20s %s"):format(tool.name, tool.version))
			else
				problems[#problems + 1] = ("tool %s: could not unpack %s %s"):format(tool.name, archive, err or "")
			end
		elseif read_file(fs.joinpath(bin_dir, "." .. tool.name .. ".version")) ~= tool.version then
			problems[#problems + 1] = ("tool %s: no %s_%s_* archive in %s (optional)"):format(tool.name, tool.name, tool.version, dir)
		end
	end

	return problems
end

function M.install(m, opts)
	local log, pack_dir, site = opts.log, opts.pack_dir, data_site()
	local stage = fs.joinpath(vim.fn.stdpath("cache"), "offline-stage")
	rm_rf(stage)
	vim.fn.mkdir(stage, "p")
	local sources = index_sources(opts.dir, stage, log)
	local problems = {}

	-- 1. Plugins
	vim.fn.mkdir(pack_dir, "p")
	local wanted = {}
	for _, p in ipairs(m.plugins) do
		wanted[p.name] = true
		local from = sources[p.dir] or sources[p.name]
		local dest = fs.joinpath(pack_dir, p.name)
		local have = read_file(fs.joinpath(dest, ".offline-rev"))
		if not from then
			if have ~= p.rev then problems[#problems + 1] = ("plugin %s: no archive %s.tar.gz in %s"):format(p.name, p.dir, opts.dir) end
		else
			-- Keep a previously placed native library (blink) across reinstalls.
			local keep_lib = fs.joinpath(dest, "target", "release")
			local saved = uv.fs_stat(keep_lib) and fs.joinpath(stage, "keep-" .. p.name) or nil
			if saved then copy_dir(keep_lib, saved) end
			copy_dir(from, dest)
			rm_rf(fs.joinpath(dest, ".git"))
			if saved then copy_dir(saved, keep_lib) end
			write_file(fs.joinpath(dest, ".offline-rev"), p.rev)
			log(("plugin %-20s %s"):format(p.name, p.rev:sub(1, 12)))
		end
	end
	-- Remove plugins that are no longer in the spec (this dir is fully managed).
	for name, kind in fs.dir(pack_dir) do
		if kind == "directory" and not wanted[name] then
			rm_rf(fs.joinpath(pack_dir, name))
			log("remove " .. name)
		end
	end

	-- 2. blink.cmp prebuilt fuzzy matcher. Any "<triple>.so/.dylib" in the dir.
	local blink = fs.joinpath(pack_dir, "blink.cmp")
	if uv.fs_stat(blink) then
		for name in fs.dir(opts.dir) do
			if name:match("%-unknown%-linux%-%w+%.so$") or name:match("%-apple%-darwin%.dylib$") or name:match("%-pc%-windows%-msvc%.dll$") then
				local ext = name:match("(%.%w+)$")
				if ext == lib_ext then
					local out = fs.joinpath(blink, "target", "release", "libblink_cmp_fuzzy" .. ext)
					vim.fn.mkdir(fs.dirname(out), "p")
					assert(uv.fs_copyfile(fs.joinpath(opts.dir, name), out))
					log("blink  fuzzy library <- " .. name)
				end
			end
		end
	end

	-- 3. Tree-sitter parsers (compiled locally) + queries from nvim-treesitter.
	local ts = fs.joinpath(pack_dir, "nvim-treesitter")
	if not uv.fs_stat(ts) then
		problems[#problems + 1] = "nvim-treesitter not installed: skipping parsers"
	else
		for _, p in ipairs(m.parsers) do
			if p.url then
				local revfile = fs.joinpath(site, "parser-info", p.lang .. ".revision")
				local up_to_date = read_file(revfile) == p.rev and uv.fs_stat(fs.joinpath(site, "parser", p.lang .. ".so"))
				local root = sources[p.dir]
				if root and not up_to_date then
					local ok, err = compile_parser(p, root, site, stage)
					if ok then
						write_file(revfile, p.rev)
						log(("parser %-20s %s"):format(p.lang, p.rev:sub(1, 12)))
					else
						problems[#problems + 1] = ("parser %s: %s"):format(p.lang, err)
					end
				elseif not root and not up_to_date then
					problems[#problems + 1] = ("parser %s: no archive %s.tar.gz"):format(p.lang, p.dir)
				end
			end
			local q = fs.joinpath(ts, "runtime", "queries", p.lang)
			if uv.fs_stat(q) then copy_dir(q, fs.joinpath(site, "queries", p.lang)) end
		end
	end

	-- 4. Tools
	vim.list_extend(problems, M.install_tools(m, opts.dir, stage, log))

	rm_rf(stage)
	return problems
end

---------------------------------------------------------------------------
-- Status
---------------------------------------------------------------------------
function M.status(m, pack_dir)
	local lines, site = {}, data_site()
	for _, p in ipairs(m.plugins) do
		local have = read_file(fs.joinpath(pack_dir, p.name, ".offline-rev"))
		local state = not have and "MISSING" or have == p.rev and "ok" or ("outdated (" .. have:sub(1, 12) .. ")")
		lines[#lines + 1] = ("plugin %-20s %s"):format(p.name, state)
	end
	local lib = fs.joinpath(pack_dir, "blink.cmp", "target", "release", "libblink_cmp_fuzzy" .. lib_ext)
	lines[#lines + 1] = ("blink  %-20s %s"):format("fuzzy library", uv.fs_stat(lib) and "ok" or "missing (Lua fallback)")
	for _, tool in ipairs(m.tools or {}) do
		local have = read_file(fs.joinpath(vim.fn.stdpath("data"), "bin", "." .. tool.name .. ".version"))
		local sys = vim.fn.exepath(tool.name)
		local state = have == tool.version and "ok" or have and ("outdated (" .. have .. ")")
			or (sys ~= "" and ("not bundled (system: " .. sys .. ")") or "MISSING (optional)")
		lines[#lines + 1] = ("tool   %-20s %s"):format(tool.name, state)
	end
	for _, p in ipairs(m.parsers) do
		if p.url then
			local have = read_file(fs.joinpath(site, "parser-info", p.lang .. ".revision"))
			local state = not have and "MISSING" or have == p.rev and "ok" or "outdated"
			lines[#lines + 1] = ("parser %-20s %s"):format(p.lang, state)
		end
	end
	return lines
end

return M
