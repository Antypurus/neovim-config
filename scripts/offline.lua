-- Offline plugin management. Run with Neovim's Lua interpreter:
--
--   nvim -l scripts/offline.lua manifest            (online) regenerate pack-manifest.json
--   nvim -l scripts/offline.lua urls [--triple T]   list every URL to download (for the proxy)
--   nvim -l scripts/offline.lua fetch <dir> [--triple T]
--                                                   download everything with curl (honours
--                                                   https_proxy). Run online, or offline through a proxy.
--   nvim -l scripts/offline.lua install <dir|bundle.zip>
--                                                   install from a dir of downloaded archives,
--                                                   or from a bundle zip (below)
--   nvim -l scripts/offline.lua status              compare installed versions with the manifest
--   nvim -l scripts/offline.lua tools [dir]         download (unless [dir] has them) and install
--                                                   only the standalone tools (lazygit, plantuml,
--                                                   mermaid-ascii) into stdpath("data")/bin.
--                                                   Works online too: no plugin changes.
--   nvim -l scripts/offline.lua bundle [out] [--triple T[,T...]] [--no-codelldb] [--upload TAG]
--                                                   (online) everything for an offline machine in
--                                                   one zip: plugins, parser sources (grammar-only
--                                                   ones pre-generated), blink library, tools,
--                                                   codelldb. Default name nvim-offline-<triple>.zip.
--                                                   --upload: attach to GitHub release TAG (gh CLI)
--                                                   and print the wget line for the work machine.
--
-- --triple picks the platform for the native downloads (blink library, tools,
-- codelldb). Default: this machine. Full names (x86_64-unknown-linux-gnu,
-- aarch64-apple-darwin, x86_64-pc-windows-msvc, ...) or short ones: linux,
-- linux-arm, mac (Apple silicon), mac-intel, windows, windows-arm, all.
-- `bundle` takes several (comma-separated, or `all`): one zip per platform.
-- "none" (urls/fetch) skips native downloads.
-- Typical work flow: see README.md ("Offline machines").

local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(vim.fn.fnamemodify(script, ":p"))))
package.path = ("%s/lua/?.lua;%s/lua/?/init.lua;"):format(root, root) .. package.path

local offline = require("config.offline")
offline.root = root
local machine = require("config.machine")

local function log(s) io.stdout:write(s, "\n") end
local function die(s)
	io.stderr:write("error: ", s, "\n")
	os.exit(1)
end

local args, flags = {}, {}
do
	local i = 1
	while i <= #arg do
		local a = arg[i]
		if a == "--no-codelldb" then
			flags["no-codelldb"] = true
			i = i + 1
		elseif a:match("^%-%-") then
			flags[a:sub(3)] = arg[i + 1]
			i = i + 2
		else
			args[#args + 1] = a
			i = i + 1
		end
	end
end
local cmd = args[1]
local triples = { offline.detect_triple() }
if flags.triple then
	local ok_t, res = pcall(offline.parse_triples, flags.triple, cmd ~= "bundle")
	if not ok_t then die(res) end
	triples = res
end
local triple = triples[1]
if flags.triple and #triples > 1 and cmd ~= "bundle" then die("several platforms only work with `bundle`") end

-- Unexpected errors (a failed system call, a bug) come with a stack trace, so a
-- report says where they happened. Expected ones from die() exit before this.
local ok, err = xpcall(function()
	if cmd == "manifest" then
		log("wrote " .. offline.write_manifest())
	elseif cmd == "urls" then
		for _, d in ipairs(offline.downloads(offline.read_manifest(), triple)) do
			log(d.url)
		end
	elseif cmd == "fetch" then
		local dir = args[2] or die("usage: fetch <dir>")
		local failed = offline.fetch(offline.read_manifest(), vim.fs.normalize(vim.fn.fnamemodify(dir, ":p")), triple, log)
		if #failed > 0 then die(#failed .. " download(s) failed") end
		log("done. Copy " .. dir .. " to the offline machine and run: nvim -l scripts/offline.lua install <dir>")
	elseif cmd == "install" then
		local dir = args[2] or die("usage: install <dir|bundle.zip>")
		dir = vim.fs.normalize(vim.fn.fnamemodify(dir, ":p"))
		local m = offline.read_manifest()
		local st = vim.uv.fs_stat(dir) or die("no such file or dir: " .. dir)
		-- The source must not live where install writes (it would delete its own input).
		local norm = function(p) return (vim.fs.normalize(p):gsub("/+$", "")) .. "/" end
		for _, target in ipairs({ machine.pack_dir, vim.fs.joinpath(vim.fn.stdpath("data"), "site") }) do
			if norm(dir):sub(1, #norm(target)) == norm(target) then
				die(("%s is inside %s, where install puts things. Pass the zip itself, or unzip it somewhere else (e.g. ~/nvim-offline)."):format(dir, target))
			end
		end
		local vsix
		local info
		if st.type == "file" then
			log("unpack " .. dir)
			dir, info = offline.unpack_bundle(dir)
		else
			-- An unzipped bundle works too.
			local f = io.open(vim.fs.joinpath(dir, offline.bundle_info))
			if f then
				info = vim.json.decode(f:read("*a"))
				f:close()
			end
		end
		if info then
			log(("bundle %s, config %s, built %s"):format(info.triple, info.config, info.built))
			if info.triple ~= triple then log(("WARNING: bundle is for %s, this machine is %s"):format(info.triple, triple)) end
			local diff = offline.bundle_mismatches(m, dir)
			if #diff > 0 then
				log(("WARNING: %d plugin(s) differ between the bundle and this config (%s).\n"
					.. "         Pull the config to the bundle's commit (%s), or rebuild the bundle."):format(#diff, table.concat(diff, ", "), info.config))
			end
			for name in vim.fs.dir(dir) do
				if name:match("^codelldb%-.*%.vsix$") then vsix = vim.fs.joinpath(dir, name) end
			end
		end
		local problems = offline.install(m, { dir = dir, pack_dir = machine.pack_dir, log = log })
		if vsix then
			log("\ncodelldb <- " .. vim.fs.basename(vsix))
			local r = vim.system({ vim.v.progpath, "-l", vim.fs.joinpath(root, "scripts", "codelldb.lua"), "--from", vsix }, { text = true }):wait()
			log(vim.trim((r.stdout or "") .. (r.stderr or "")))
			if r.code ~= 0 then problems[#problems + 1] = "codelldb: install failed (see above)" end
		end
		-- Mark this machine as offline (config/machine.lua): no local.lua needed.
		vim.fn.mkdir(vim.fs.dirname(machine.offline_marker), "p")
		local mf = io.open(machine.offline_marker, "w")
		if mf then
			mf:write(vim.json.encode({ installed = os.date("!%Y-%m-%d %H:%M UTC"), bundle = info }), "\n")
			mf:close()
		end
		package.loaded["config.machine"] = nil -- re-read: the marker exists now
		log(require("config.machine").offline and ("\noffline mode: on for this machine (marker: " .. machine.offline_marker .. ")")
			or "\nNOTE: NVIM_OFFLINE=0 or `offline = false` in local.lua keeps this machine in online mode.")
		if #problems > 0 then
			log("\nproblems:")
			for _, p in ipairs(problems) do
				log("  " .. p)
			end
			os.exit(2)
		end
		log("\nall installed. Restart nvim (or <leader>rR).")
	elseif cmd == "tools" then
		local m = offline.read_manifest()
		local only = { plugins = {}, parsers = {}, tools = m.tools }
		local dir = args[2] and vim.fs.normalize(vim.fn.fnamemodify(args[2], ":p"))
			or vim.fs.joinpath(vim.fn.stdpath("cache"), "tool-downloads")
		local failed = offline.fetch(only, dir, triple, log)
		local stage = vim.fs.joinpath(vim.fn.stdpath("cache"), "tool-stage")
		vim.fn.delete(stage, "rf")
		vim.fn.mkdir(stage, "p")
		local problems = offline.install_tools(only, dir, stage, log)
		vim.fn.delete(stage, "rf")
		for _, p in ipairs(problems) do
			log("  " .. p)
		end
		if #failed > 0 then die(#failed .. " download(s) failed") end
	elseif cmd == "bundle" then
		local m = offline.read_manifest()
		if not triple then die("could not detect this machine's platform: pass --triple") end
		if args[2] and #triples > 1 then die("give no output name with several --triple values") end
		local outs = {}
		for _, t in ipairs(triples) do
			local out = args[2] or ("nvim-offline-" .. t .. ".zip")
			out = vim.fs.normalize(vim.fn.fnamemodify(out, ":p"))
			log(("\n== %s -> %s"):format(t, out))
			local _, failed = offline.bundle(m, { triple = t, out = out, codelldb = not flags["no-codelldb"], log = log })
			if #failed > 0 then die(#failed .. " download(s) failed for " .. t .. "; the zip is incomplete") end
			local st = vim.uv.fs_stat(out)
			log(("wrote %s (%.1f MB)"):format(out, st.size / 1048576))
			outs[#outs + 1] = out
		end

		-- owner/repo of this config, for the download URL
		local r = vim.system({ "git", "remote", "get-url", "origin" }, { cwd = root, text = true }):wait()
		local slug = r.code == 0 and vim.trim(r.stdout):match("github%.com[:/](.-)%.git$")
			or (r.code == 0 and vim.trim(r.stdout):match("github%.com[:/](.-)/?$"))
		local tag = flags.upload
		if tag then
			if vim.fn.executable("gh") == 0 then die("--upload needs the GitHub CLI (gh); or upload the zip(s) by hand") end
			local exists = vim.system({ "gh", "release", "view", tag }, { cwd = root }):wait().code == 0
			if not exists then
				local c = vim.system({ "gh", "release", "create", tag, "--title", "Neovim offline bundle " .. tag,
					"--notes", "Plugins, parsers and tools for offline machines. Install: nvim -l scripts/offline.lua install <zip>" }, { cwd = root, text = true }):wait()
				if c.code ~= 0 then die("gh release create: " .. (c.stderr or "")) end
			end
			local up = vim.system(vim.list_extend({ "gh", "release", "upload", tag, "--clobber" }, outs), { cwd = root, text = true }):wait()
			if up.code ~= 0 then die("gh release upload: " .. (up.stderr or "")) end
			log("\nuploaded to release " .. tag)
		end
		log("\nOn the work machine (after pulling the config):")
		for _, out in ipairs(outs) do
			local name = vim.fs.basename(out)
			if slug then
				local url = ("https://github.com/%s/releases/%s/%s"):format(slug, tag and ("download/" .. tag) or "download/<tag>", name)
				log("  wget " .. url)
			end
			log("  nvim -l scripts/offline.lua install " .. name)
		end
		if not tag then
			log("\nUpload: gh release create <tag> " .. table.concat(vim.tbl_map(vim.fs.basename, outs), " ")
				.. "   (or add them to a release on github.com), or rerun with --upload <tag>")
		end
	elseif cmd == "status" then
		log("pack dir: " .. machine.pack_dir)
		for _, l in ipairs(offline.status(offline.read_manifest(), machine.pack_dir)) do
			log(l)
		end
	else
		local head = io.open(script):read("*a"):match("^(.-)\n\n")
		log((("\n" .. head):gsub("\n%-%- ?", "\n"):sub(2)))
	end
end, function(e)
	local msg = tostring(e)
	if msg:find("^command failed") or msg:find("^unknown platform") then return msg end -- already explains itself
	return msg .. "\n\n" .. debug.traceback("", 2):gsub("^\n", "")
end)
if not ok then die(tostring(err)) end
