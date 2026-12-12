-- Offline plugin management. Run with Neovim's Lua interpreter:
--
--   nvim -l scripts/offline.lua manifest            (online) regenerate pack-manifest.json
--   nvim -l scripts/offline.lua urls [--triple T]   list every URL to download (for the proxy)
--   nvim -l scripts/offline.lua fetch <dir> [--triple T]
--                                                   download everything with curl (honours
--                                                   https_proxy). Run online, or offline through a proxy.
--   nvim -l scripts/offline.lua install <dir>       install from a dir of downloaded archives
--   nvim -l scripts/offline.lua status              compare installed versions with the manifest
--   nvim -l scripts/offline.lua tools [dir]         download (unless [dir] has them) and install
--                                                   only the standalone tools (lazygit, plantuml,
--                                                   mermaid-ascii) into stdpath("data")/bin.
--                                                   Works online too: no plugin changes.
--
-- --triple picks the blink.cmp native library to download, e.g.
-- x86_64-unknown-linux-gnu. Default: this machine. "none" skips it.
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
		if a:match("^%-%-") then
			flags[a:sub(3)] = arg[i + 1]
			i = i + 2
		else
			args[#args + 1] = a
			i = i + 1
		end
	end
end
local cmd = args[1]
local triple = flags.triple or offline.detect_triple()

local ok, err = pcall(function()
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
		local dir = args[2] or die("usage: install <dir>")
		dir = vim.fs.normalize(vim.fn.fnamemodify(dir, ":p"))
		local problems = offline.install(offline.read_manifest(), { dir = dir, pack_dir = machine.pack_dir, log = log })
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
	elseif cmd == "status" then
		log("pack dir: " .. machine.pack_dir)
		for _, l in ipairs(offline.status(offline.read_manifest(), machine.pack_dir)) do
			log(l)
		end
	else
		local head = io.open(script):read("*a"):match("^(.-)\n\n")
		log((("\n" .. head):gsub("\n%-%- ?", "\n"):sub(2)))
	end
end)
if not ok then die(tostring(err)) end
