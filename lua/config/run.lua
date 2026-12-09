-- Project run command.
--   <F5>        run it (as a task: live log in the build panel, notification,
--               errors beside the log, <Esc><Esc> closes). <F5> again restarts it.
--   <S-F5>      debugger (start/continue). See config/plugins/debug.lua.
--   :Run        same as <F5>
--   :RunSet [cmd]   set and remember the command for this project
--                   (no argument: prompt, pre-filled with the current one)
--   :RunReset   forget the remembered command
--   <leader>os  set the command (prompt)
--
-- Which command runs, first match wins:
--   1. remembered for this project (:RunSet, or answering the F5 prompt).
--      Stored in stdpath("data")/run_commands.json, not in the repo.
--   2. vim.g.run_command: a project default, e.g. in the project's .nvim.lua:
--          vim.g.run_command = "cargo run --release -- --port 8080"
--      or .nvimrc:  let g:run_command = "make -j8 && ./build/app"
--   3. otherwise <F5> asks, pre-filled with a guess for the project type.
--
-- The command runs in a shell from the project root (git root of the cwd), so
-- `&&`, pipes and env vars work. `%` expands to the current file, as on Vim's
-- command line (`\%` for a literal %).
-- Errors are parsed with the matching compiler's 'errorformat' from Neovim's
-- runtime: cargo, go, make, gcc, pytest, tsc, ... (first word of the command).
local M = {}

local store = vim.fs.joinpath(vim.fn.stdpath("data"), "run_commands.json")
local is_win = vim.fn.has("win32") == 1

local function root() return vim.fs.normalize(vim.fs.root(vim.fn.getcwd(), ".git") or vim.fn.getcwd()) end

local function load()
	local f = io.open(store, "r")
	if not f then return {} end
	local ok, t = pcall(vim.json.decode, f:read("*a"))
	f:close()
	return ok and type(t) == "table" and t or {}
end

local function save(t)
	vim.fn.mkdir(vim.fs.dirname(store), "p")
	local f = io.open(store, "w")
	if f then
		f:write(vim.json.encode(t))
		f:close()
	end
end

--- The command that <F5> would run, and where it came from.
function M.current()
	local remembered = load()[root()]
	if remembered and remembered ~= "" then return remembered, "remembered" end
	local g = vim.g.run_command
	if type(g) == "string" and g ~= "" then return g, "project default (vim.g.run_command)" end
	return nil, nil
end

--- A starting suggestion for the prompt, from the project's files.
local function guess()
	local r = root()
	local has = function(f) return vim.uv.fs_stat(vim.fs.joinpath(r, f)) ~= nil end
	if has("Cargo.toml") then return "cargo run" end
	if has("go.mod") or has("go.work") then return "go run ." end
	if has("CMakeLists.txt") then return "cmake --build build" end
	if has("Makefile") or has("makefile") then return "make" end
	if has("package.json") then return "npm run dev" end
	if has("pyproject.toml") or vim.bo.filetype == "python" then return "python3 %" end
	return ""
end

--- 'errorformat' for a command, from $VIMRUNTIME/compiler/<name>.vim.
local efm_alias = {
	cmake = is_win and "msvc" or "gcc",
	ninja = is_win and "msvc" or "gcc",
	cl = "msvc",
	cc = "gcc",
	["c++"] = "gcc",
	["g++"] = "gcc",
	clang = "gcc",
	["clang++"] = "gcc",
	python = "pyunit",
	python3 = "pyunit",
	py = "pyunit",
	npx = nil,
}
local efm_cache = {}
local function errorformat_for(cmd)
	local word = (cmd:match("^%s*(%S+)") or ""):gsub("^.*[/\\]", ""):gsub("%.exe$", ""):lower()
	if word == "npx" or word == "uv" then word = (cmd:match("^%s*%S+%s+(%S+)") or ""):lower() end -- npx tsc, uv run ...
	local compiler = efm_alias[word] or word
	if efm_cache[compiler] == nil then
		efm_cache[compiler] = false
		if #vim.api.nvim_get_runtime_file("compiler/" .. compiler .. ".vim", false) > 0 then
			local buf = vim.api.nvim_create_buf(false, true)
			pcall(vim.api.nvim_buf_call, buf, function() vim.cmd("compiler " .. compiler) end)
			efm_cache[compiler] = vim.bo[buf].errorformat
			vim.api.nvim_buf_delete(buf, { force = true })
		end
	end
	return efm_cache[compiler] or nil
end

local function start(cmd)
	local expanded = vim.fn.expandcmd(cmd)
	local ok, overseer = pcall(require, "overseer")
	if not ok then
		-- No task runner: a plain terminal at the bottom.
		vim.cmd("botright " .. math.floor(vim.o.lines * 0.3) .. "split | terminal " .. expanded)
		return
	end
	-- Same components as every task (config/plugins/tasks.lua), but with this
	-- tool's errorformat, and "unique" so <F5> again restarts the run.
	local components = vim.deepcopy(require("overseer.config").component_aliases.default)
	local efm = errorformat_for(expanded)
	for i, c in ipairs(components) do
		if (type(c) == "table" and c[1] or c) == "on_output_quickfix" then
			components[i] = vim.tbl_extend("force", type(c) == "table" and c or { c }, { errorformat = efm })
		end
	end
	table.insert(components, { "unique", replace = true })
	overseer.new_task({ name = "run: " .. cmd, cmd = expanded, cwd = root(), components = components }):start()
end

--- Prompt for the command and remember it for this project. Runs it after if `then_run`.
function M.set(cmd, then_run)
	local function remember(c)
		c = c and vim.trim(c) or ""
		if c == "" then return end
		local t = load()
		t[root()] = c
		save(t)
		vim.notify(("Run command for %s:\n  %s"):format(vim.fs.basename(root()), c))
		if then_run then start(c) end
	end
	if cmd and vim.trim(cmd) ~= "" then return remember(cmd) end
	local default = M.current() or guess()
	local input = (package.loaded["snacks"] and Snacks.input) or vim.ui.input
	input({ prompt = "Run command (" .. vim.fs.basename(root()) .. ")", default = default, completion = "shellcmd" }, remember)
end

function M.reset()
	local t = load()
	local had = t[root()]
	t[root()] = nil
	save(t)
	local now = M.current()
	vim.notify(
		(had and "Forgot the remembered run command." or "No remembered run command for this project.")
			.. (now and ("\nF5 now runs the project default: " .. now) or "\nF5 will ask for a command.")
	)
end

function M.run()
	local cmd = M.current()
	if cmd then return start(cmd) end
	M.set(nil, true)
end

local map = require("config.util").map
map("n", "<F5>", M.run, "Run project command")
map("n", "<leader>os", function() M.set() end, "Set run command (F5)")
vim.api.nvim_create_user_command("Run", M.run, { desc = "Run the project command (F5)" })
vim.api.nvim_create_user_command("RunSet", function(o) M.set(o.args) end, { nargs = "*", complete = "shellcmd", desc = "Set the project run command" })
vim.api.nvim_create_user_command("RunReset", M.reset, { desc = "Forget the remembered run command" })

return M
