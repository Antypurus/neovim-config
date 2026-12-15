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

--- vim.fs.dir(), but every entry has a real type. On filesystems that don't
--- report types in listings (NFS, some XFS/overlay setups), Neovim before 0.13
--- returns nil, and a folder taken for a file fails later with EISDIR.
local function ls(root, opts)
	local it = fs.dir(root, opts)
	return function()
		local name, kind = it()
		if name and kind ~= "file" and kind ~= "directory" and kind ~= "link" then
			local st = uv.fs_lstat(fs.joinpath(root, name))
			kind = st and (st.type == "symlink" and "link" or st.type) or kind
		end
		return name, kind
	end
end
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
--- JSON with object keys sorted: the same data always gives the same text, so
--- the committed manifest only changes when its content does.
local function stable_json(v)
	if type(v) ~= "table" or vim.islist(v) and (#v > 0 or next(v) == nil) then
		if type(v) == "table" then
			local items = {}
			for i, x in ipairs(v) do
				items[i] = stable_json(x)
			end
			return "[" .. table.concat(items, ",") .. "]"
		end
		return vim.json.encode(v)
	end
	local keys = vim.tbl_keys(v)
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do
		parts[#parts + 1] = vim.json.encode(k) .. ":" .. stable_json(v[k])
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

local function encode(m)
	local lines = { "{" }
	local function obj(t, keys)
		local parts = {}
		for _, k in ipairs(keys) do
			if t[k] ~= nil then parts[#parts + 1] = ("%s: %s"):format(vim.json.encode(k), stable_json(t[k])) end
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
	if m.tools and #m.tools > 0 then list("tools", m.tools, { "name", "version", "url", "os", "arch", "ext", "unavailable", "keep_dir" }) end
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

--- Platforms with prebuilt libraries/tools ("triples", as blink.cmp names them).
M.triples = {
	"x86_64-unknown-linux-gnu", "aarch64-unknown-linux-gnu",
	"x86_64-unknown-linux-musl", "aarch64-unknown-linux-musl",
	"x86_64-apple-darwin", "aarch64-apple-darwin",
	"x86_64-pc-windows-msvc", "aarch64-pc-windows-msvc",
}
--- Short names. "all" = every common desktop platform (no musl).
M.triple_aliases = {
	linux = { "x86_64-unknown-linux-gnu" },
	["linux-arm"] = { "aarch64-unknown-linux-gnu" },
	mac = { "aarch64-apple-darwin" }, -- Apple silicon
	["mac-intel"] = { "x86_64-apple-darwin" },
	windows = { "x86_64-pc-windows-msvc" },
	["windows-arm"] = { "aarch64-pc-windows-msvc" },
	all = { "x86_64-unknown-linux-gnu", "aarch64-unknown-linux-gnu", "x86_64-apple-darwin",
		"aarch64-apple-darwin", "x86_64-pc-windows-msvc", "aarch64-pc-windows-msvc" },
}

--- "linux,windows" / "all" / full triples -> list of triples. Errors on unknown names.
function M.parse_triples(s, allow_none)
	local out, seen = {}, {}
	for _, word in ipairs(vim.split(s, "[,%s]+", { trimempty = true })) do
		local list = M.triple_aliases[word:lower()]
			or (vim.tbl_contains(M.triples, word) and { word })
			or (allow_none and word == "none" and { "none" })
		if not list then
			error(("unknown platform %q. Use one of:\n  %s\n  or a short name: %s"):format(
				word, table.concat(M.triples, "\n  "), table.concat(vim.tbl_keys(M.triple_aliases), ", ")), 0)
		end
		for _, t in ipairs(list) do
			if not seen[t] then
				seen[t] = true
				out[#out + 1] = t
			end
		end
	end
	return out
end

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

--- Download `url` to `dest` unless it is already there. Returns true on success.
local function fetch_one(url, dest, log)
	if uv.fs_stat(dest) then
		log("have   " .. fs.basename(dest))
		return true
	end
	log("fetch  " .. url)
	-- curl honours https_proxy/HTTPS_PROXY/ALL_PROXY from the environment.
	local r = vim.system({ "curl", "-fsSL", "--retry", "2", "-o", dest .. ".part", url }):wait()
	if r.code == 0 then
		uv.fs_rename(dest .. ".part", dest)
		return true
	end
	os.remove(dest .. ".part")
	log("  FAILED (" .. r.code .. ")")
	return false
end

function M.fetch(m, dir, triple, log)
	vim.fn.mkdir(dir, "p")
	local failed = {}
	for _, d in ipairs(M.downloads(m, triple)) do
		if not fetch_one(d.url, fs.joinpath(dir, d.file), log) then failed[#failed + 1] = d.url end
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
local function copy_file(s, d)
	local ok, err = uv.fs_copyfile(s, d)
	if not ok then error(("copy %s -> %s: %s"):format(s, d, tostring(err)), 0) end
end

local function copy_tree(from, to)
	vim.fn.mkdir(to, "p")
	for name, kind in ls(from) do
		local s, d = fs.joinpath(from, name), fs.joinpath(to, name)
		if kind == "link" then
			local real = uv.fs_realpath(s)
			local st = real and uv.fs_stat(real)
			if st then
				if st.type == "directory" then
					copy_tree(real, d)
				else
					copy_file(real, d)
				end
			end
		elseif kind == "directory" then
			copy_tree(s, d)
		elseif kind == "file" then
			copy_file(s, d)
		end -- sockets/fifos/devices: nothing to copy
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
	if uv.fs_stat(to) and uv.fs_stat(to).type == "directory" then rm_rf(to) end
	if not uv.fs_rename(from, to) then
		copy_file(from, to .. ".tmp")
		os.remove(to)
		local ok, err = uv.fs_rename(to .. ".tmp", to)
		if not ok then error(("move %s -> %s: %s"):format(from, to, tostring(err)), 0) end
	end
end

--- Extract a .tar.gz/.tgz/.zip. On Windows 10+ and macOS, `tar` is bsdtar and
--- reads zip too. On Linux, zip needs `unzip` (GNU tar can't read zip).
local function extract(path, out)
	-- Windows: System32's tar is bsdtar (reads zip). Git for Windows often puts
	-- its GNU tar first on PATH, which can't.
	if path:match("%.zip$") and is_win then
		local t = fs.joinpath(vim.env.SystemRoot or "C:/Windows", "System32", "tar.exe")
		if uv.fs_stat(t) then return sh({ t, "-xf", path, "-C", out }) end
	end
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
	for name, kind in ls(dir) do
		local path = fs.joinpath(dir, name)
		if kind == "directory" then
			found[name] = path
		elseif name:match("%.tar%.gz$") or name:match("%.tgz$") or name:match("%.zip$") then
			local out = fs.joinpath(stage, name)
			vim.fn.mkdir(out, "p")
			local ok, err = pcall(extract, path, out)
			if ok then
				for top, k in ls(out) do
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

--- `tree-sitter generate` the way nvim-treesitter runs it: from src/grammar.json
--- when the grammar ships one (no Node.js needed), at Neovim's parser ABI.
local function ts_generate(src_root)
	local cmd = { "tree-sitter", "generate", "--abi", tostring(vim.treesitter.language_version) }
	if uv.fs_stat(fs.joinpath(src_root, "src", "grammar.json")) then cmd[#cmd + 1] = "src/grammar.json" end
	sh(cmd, { cwd = src_root, env = { TREE_SITTER_JS_RUNTIME = "native" } })
end

--- `generated`: dir with <lang>/src from `bundle` (parser.c already generated),
--- so offline boxes don't need the tree-sitter CLI.
local function compile_parser(p, root, site, stage, generated)
	local src_root = p.location and fs.joinpath(root, p.location) or root
	local src = fs.joinpath(src_root, "src")
	local pre = generated and fs.joinpath(generated, p.lang, "src")
	if pre and uv.fs_stat(fs.joinpath(pre, "parser.c")) and read_file(fs.joinpath(generated, p.lang, ".rev")) == p.rev then
		copy_tree(pre, src)
	elseif p.generate or not uv.fs_stat(fs.joinpath(src, "parser.c")) then
		if vim.fn.executable("tree-sitter") == 0 then
			return false, "needs `tree-sitter generate` but the tree-sitter CLI is not installed (a bundle made with `bundle` on a machine that has it avoids this)"
		end
		ts_generate(src_root)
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
		local tok, terr = pcall(function()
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
				for name, kind in ls(out, { depth = 3 }) do
					if kind == "file" and vim.fs.basename(name) == exe then found = fs.joinpath(out, name) end
				end
			end
			if found and tool.keep_dir then
				-- The binary loads libraries from its own folder: keep the folder.
				local dest = fs.joinpath(vim.fn.stdpath("data"), "tools", tool.name)
				copy_dir(fs.dirname(found), dest)
				if not is_win then uv.fs_chmod(fs.joinpath(dest, exe), tonumber("755", 8)) end
				os.remove(fs.joinpath(bin_dir, exe)) -- older single-binary install
				vim.fn.mkdir(bin_dir, "p")
			elseif found then
				vim.fn.mkdir(bin_dir, "p")
				move_file(found, fs.joinpath(bin_dir, exe))
				if not is_win then uv.fs_chmod(fs.joinpath(bin_dir, exe), tonumber("755", 8)) end
			end
			if found then
				write_file(fs.joinpath(bin_dir, "." .. tool.name .. ".version"), tool.version)
				log(("tool   %-20s %s"):format(tool.name, tool.version))
			else
				problems[#problems + 1] = ("tool %s: could not unpack %s %s"):format(tool.name, archive, err or "")
			end
		elseif read_file(fs.joinpath(bin_dir, "." .. tool.name .. ".version")) ~= tool.version then
			problems[#problems + 1] = ("tool %s: no %s_%s_* archive in %s (optional)"):format(tool.name, tool.name, tool.version, dir)
		end
		end) -- one broken tool is reported, the rest still install
		if not tok then problems[#problems + 1] = ("tool %s: %s"):format(tool.name, terr) end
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
			-- One bad plugin is reported and skipped, not the end of the install.
			local ok, err = pcall(function()
				if saved then copy_dir(keep_lib, saved) end
				copy_dir(from, dest)
				rm_rf(fs.joinpath(dest, ".git"))
				if saved then copy_dir(saved, keep_lib) end
				write_file(fs.joinpath(dest, ".offline-rev"), p.rev)
			end)
			if ok then
				log(("plugin %-20s %s"):format(p.name, p.rev:sub(1, 12)))
			else
				problems[#problems + 1] = ("plugin %s: %s"):format(p.name, err)
			end
		end
	end
	-- Remove plugins that are no longer in the spec (this dir is fully managed).
	for name, kind in ls(pack_dir) do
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
					copy_file(fs.joinpath(opts.dir, name), out)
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
					local pok, ok, err = pcall(compile_parser, p, root, site, stage, fs.joinpath(opts.dir, "generated"))
					if not pok then ok, err = false, ok end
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

---------------------------------------------------------------------------
-- Bundle: everything an offline machine needs, in one zip
---------------------------------------------------------------------------
M.bundle_info = "bundle-info.json"

--- codelldb release asset for a triple (same names as scripts/codelldb.lua).
function M.codelldb_asset(triple)
	local os = triple:find("darwin") and "darwin" or triple:find("windows") and "win32" or "linux"
	local arch = triple:match("^aarch64") and "arm64" or "x64"
	local file = ("codelldb-%s-%s.vsix"):format(os, arch)
	return "https://github.com/vadimcn/codelldb/releases/latest/download/" .. file, file
end

--- bsdtar: reads and writes zip. Windows/macOS ship it; on Linux it's optional.
local function bsdtar()
	if is_win then
		local t = fs.joinpath(vim.env.SystemRoot or "C:/Windows", "System32", "tar.exe")
		if uv.fs_stat(t) then return t end
	elseif is_mac and uv.fs_stat("/usr/bin/tar") then
		return "/usr/bin/tar" -- plain `tar` may be Homebrew's GNU tar
	end
	if vim.fn.executable("bsdtar") == 1 then return "bsdtar" end
end

--- Pack the contents of `dir` (not the dir itself) into `out` (.zip or .tar.gz).
local function pack(dir, out)
	local names = {}
	for name in fs.dir(dir) do
		names[#names + 1] = name
	end
	table.sort(names)
	os.remove(out)
	if out:match("%.tar%.gz$") or out:match("%.tgz$") then
		return sh(vim.list_extend({ "tar", "-czf", out }, names), { cwd = dir })
	end
	local t = bsdtar()
	if t then return sh(vim.list_extend({ t, "-a", "-cf", out }, names), { cwd = dir }) end
	if vim.fn.executable("zip") == 1 then return sh(vim.list_extend({ "zip", "-qr", out }, names), { cwd = dir }) end
	error("need `zip` or bsdtar to write a .zip (or name the output .tar.gz)", 0)
end

--- Short commit of the config, marked when the manifest has uncommitted
--- changes (then the work machine can't pull exactly what the bundle matches).
local function git_rev(dir)
	local r = vim.system({ "git", "rev-parse", "--short", "HEAD" }, { cwd = dir, text = true }):wait()
	if r.code ~= 0 then return nil end
	local d = vim.system({ "git", "status", "--porcelain", "--", "pack-manifest.json" }, { cwd = dir, text = true }):wait()
	return vim.trim(r.stdout) .. (vim.trim(d.stdout or "") ~= "" and "+uncommitted-manifest" or "")
end

local bundle_readme = [[
Neovim offline bundle for %s
Built %s from config %s (Neovim %s).

Install (from the config dir, ~/.config/nvim or %%LOCALAPPDATA%%\nvim):

    nvim -l scripts/offline.lua install <this zip>

The config itself is not in here: pull it first, at the commit above or later
(the plugin versions come from its pack-manifest.json).
]]

--- Download everything for `triple` and pack it into one zip.
--- Downloads are cached in stdpath("cache")/offline-bundle/<triple>, so a rebuild
--- only fetches what changed. Returns the zip path and the URLs that failed.
---@param opts { triple: string, out: string, codelldb?: boolean, log: fun(s: string) }
function M.bundle(m, opts)
	local log, triple = opts.log, opts.triple
	local dir = fs.joinpath(vim.fn.stdpath("cache"), "offline-bundle", triple)
	vim.fn.mkdir(dir, "p")
	local keep = { [M.bundle_info] = true, ["pack-manifest.json"] = true, ["README.txt"] = true, generated = true }

	-- 1. Plugins, parser sources, blink library, tools.
	local failed = M.fetch(m, dir, triple, log)
	for _, d in ipairs(M.downloads(m, triple)) do
		keep[d.file] = true
	end

	-- 2. codelldb (installed by scripts/codelldb.lua --from on the other side).
	if opts.codelldb ~= false then
		local url, file = M.codelldb_asset(triple)
		keep[file] = true
		-- "latest": always re-check, so a new codelldb release is picked up.
		os.remove(fs.joinpath(dir, file))
		if not fetch_one(url, fs.joinpath(dir, file), log) then failed[#failed + 1] = url end
	end

	-- 3. Parsers that must be generated from their grammar: generate here, so
	--    the offline box needs only a C compiler. parser.c is plain C, the same
	--    for every OS.
	local gen = fs.joinpath(dir, "generated")
	for _, p in ipairs(m.parsers) do
		if p.generate and p.url then
			local out = fs.joinpath(gen, p.lang)
			if read_file(fs.joinpath(out, ".rev")) == p.rev then
				log("have   generated " .. p.lang)
			elseif vim.fn.executable("tree-sitter") == 0 then
				log("skip   generated " .. p.lang .. ": no tree-sitter CLI here (the offline box will need one)")
			else
				local stage = fs.joinpath(vim.fn.stdpath("cache"), "offline-gen-" .. p.lang)
				rm_rf(stage)
				vim.fn.mkdir(stage, "p")
				local ok, err = pcall(function()
					extract(fs.joinpath(dir, p.dir .. ".tar.gz"), stage)
					local root = fs.joinpath(stage, p.dir)
					local src_root = p.location and fs.joinpath(root, p.location) or root
					ts_generate(src_root)
					rm_rf(out)
					copy_tree(fs.joinpath(src_root, "src"), fs.joinpath(out, "src"))
					write_file(fs.joinpath(out, ".rev"), p.rev)
				end)
				rm_rf(stage)
				log(ok and ("gen    " .. p.lang) or ("FAILED generating " .. p.lang .. ": " .. tostring(err)))
			end
		end
	end
	-- Generated parsers that are no longer in the manifest.
	if uv.fs_stat(gen) then
		local want = {}
		for _, p in ipairs(m.parsers) do
			if p.generate then want[p.lang] = true end
		end
		for name in fs.dir(gen) do
			if not want[name] then rm_rf(fs.joinpath(gen, name)) end
		end
	end

	-- 4. What this is, and how to install it.
	local rev = git_rev(config_root()) or "?"
	if rev:find("uncommitted") then
		log("NOTE   pack-manifest.json has uncommitted changes: commit and push it, or the work machine's config won't match this bundle")
	end
	local now = os.date("!%Y-%m-%d %H:%M UTC")
	write_file(fs.joinpath(dir, "pack-manifest.json"), read_file(M.manifest_path()) or "")
	write_file(fs.joinpath(dir, M.bundle_info), vim.json.encode({ triple = triple, config = rev, built = now, nvim = m.nvim }) .. "\n")
	write_file(fs.joinpath(dir, "README.txt"), bundle_readme:format(triple, now, rev, tostring(m.nvim)))

	-- 5. Drop files from older manifests, then pack.
	for name in fs.dir(dir) do
		if not keep[name] then
			rm_rf(fs.joinpath(dir, name))
			log("drop   " .. name .. " (not part of this bundle)")
		end
	end
	vim.fn.mkdir(fs.dirname(opts.out), "p")
	pack(dir, opts.out)
	return opts.out, failed
end

--- Unpack a bundle zip/tar.gz. Returns the dir to install from and its info.
function M.unpack_bundle(path)
	local dir = fs.joinpath(vim.fn.stdpath("cache"), "offline-unpacked")
	rm_rf(dir)
	vim.fn.mkdir(dir, "p")
	if path:match("%.zip$") and bsdtar() then
		sh({ bsdtar(), "-xf", path, "-C", dir })
	else
		extract(path, dir)
	end
	local info = read_file(fs.joinpath(dir, M.bundle_info))
	if not info then error("not a bundle made by `offline.lua bundle` (no " .. M.bundle_info .. "): " .. path, 0) end
	return dir, vim.json.decode(info)
end

--- Bundle's manifest vs. the config's: plugins whose pinned revision differs.
function M.bundle_mismatches(m, dir)
	local raw = read_file(fs.joinpath(dir, "pack-manifest.json"))
	local ok, b = pcall(vim.json.decode, raw or "")
	if not ok or type(b) ~= "table" then return {} end
	local theirs = {}
	for _, p in ipairs(b.plugins or {}) do
		theirs[p.name] = p.rev
	end
	local out = {}
	for _, p in ipairs(m.plugins) do
		if theirs[p.name] ~= p.rev then out[#out + 1] = p.name end
	end
	return out
end

return M
