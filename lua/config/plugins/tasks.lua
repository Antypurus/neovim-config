-- Tasks (overseer.nvim): run builds/tests/any shell command as tracked tasks.
--   * Live log opens in a bottom panel next to the task list (focus stays put).
--   * A notification on finish, with status and duration.
--   * Errors (gcc/clang/go/rust-style "file:line:col") go to the quickfix list.
--     On failure it opens to the right of the build output (not on top).
--   * <Esc><Esc> in the panel (list, output or errors) closes it.
--   * Finished tasks stay in the list for 30 min (failures until viewed), so
--     earlier logs remain one keypress away. <leader>ol re-runs the last one.
--
--   <leader>oc  run a shell command (prompt)      <leader>or  run a template
--   <leader>ot  task list (status + logs)          <leader>oo  output of last task
--   <leader>ol  re-run last task                    <leader>oa  actions on a task
--   <leader>oq  quickfix with the last task's errors
--
-- Templates found automatically: cargo, make, npm/yarn/pnpm scripts, just,
-- task, VS Code tasks.json, plus the CMake / Go / Python ones defined below.
-- Inside the task list: <CR> actions, o open log, p preview, dd remove, ? help.
local pack = require("config.pack")
if not pack.has("overseer.nvim") then return end

local overseer = require("overseer")
require("config.build_panel") -- <Esc><Esc> to close, errors beside the output
local map = require("config.util").map

overseer.setup({
	dap = pack.has("nvim-dap"),
	output = {
		use_terminal = true, -- keep colors (ANSI) in logs
		preserve_output = true, -- keep the previous log when a task is restarted
	},
	task_list = { direction = "bottom", min_height = 10, max_height = { 25, 0.3 } },
	component_aliases = {
		default = {
			"on_exit_set_status",
			"on_complete_notify",
			{ "open_output", on_start = "always", direction = "dock", focus = false },
			-- Fill the quickfix with parsed errors, but let config.qf_beside decide
			-- where to show it: to the right of the build output (config/build_panel.lua).
			{ "on_output_quickfix", items_only = true, open_on_exit = "never", tail = false },
			"config.qf_beside",
			{ "on_complete_dispose", timeout = 1800, require_view = { "FAILURE" } },
		},
	},
})

---------------------------------------------------------------------------
-- Extra templates (overseer ships cargo/make/npm/just/vscode, not these)
--
-- overseer v2 conditions only know filetype/dir, so project detection is done
-- with "providers": generator(search) returns this project's templates, or a
-- string saying why there are none.
---------------------------------------------------------------------------
local function cmake_provider(search)
	-- Outermost CMakeLists.txt = project root (subdirectories have their own).
	local root
	for dir in vim.fs.parents(vim.fs.joinpath(search.dir, "x")) do
		if vim.uv.fs_stat(vim.fs.joinpath(dir, "CMakeLists.txt")) then root = dir end
	end
	if not root then return "No CMakeLists.txt" end
	local build = "build"
	return {
		{
			name = "cmake configure",
			params = { build_type = { type = "enum", choices = { "Debug", "RelWithDebInfo", "Release" }, default = "Debug" } },
			builder = function(params)
				local cmd = { "cmake", "-S", ".", "-B", build, "-DCMAKE_BUILD_TYPE=" .. params.build_type, "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" }
				if vim.fn.executable("ninja") == 1 then vim.list_extend(cmd, { "-G", "Ninja" }) end
				return { cmd = cmd, cwd = root }
			end,
		},
		{ name = "cmake build", builder = function() return { cmd = { "cmake", "--build", build, "--parallel" }, cwd = root } end },
		{ name = "ctest", builder = function() return { cmd = { "ctest", "--test-dir", build, "--output-on-failure" }, cwd = root } end },
	}
end

local function go_provider(search)
	local root = vim.fs.root(search.dir, { "go.work", "go.mod" })
	if not root then return "No go.mod" end
	local t = function(name, cmd) return { name = name, builder = function() return { cmd = cmd, cwd = root } end } end
	return {
		t("go build", { "go", "build", "./..." }),
		t("go test", { "go", "test", "./..." }),
		t("go vet", { "go", "vet", "./..." }),
		t("go run .", { "go", "run", "." }),
	}
end

local py = vim.fn.exepath("python3") ~= "" and "python3" or "python"

local function pytest_provider(search)
	local root = vim.fs.root(search.dir, { "pytest.ini", "pyproject.toml", "setup.cfg", "tox.ini" })
	if not root then return "No Python project config" end
	return { { name = "pytest", builder = function() return { cmd = { py, "-m", "pytest", "-q" }, cwd = root } end } }
end

local file_templates = {
	{
		name = "python: run current file",
		condition = { filetype = { "python" } },
		builder = function() return { cmd = { py, vim.fn.expand("%:p") } } end,
	},
	{
		name = "run current script",
		condition = { filetype = { "sh", "bash", "zsh", "ps1", "lua" } },
		builder = function()
			local file, ft = vim.fn.expand("%:p"), vim.bo.filetype
			if ft == "lua" then return { cmd = { "nvim", "-l", file } } end
			return { cmd = { ({ sh = "sh", bash = "bash", zsh = "zsh", ps1 = "pwsh" })[ft], file } }
		end,
	},
}

-- register_template is global and cumulative: only register once per session.
if not _G.__cfg_tasks_registered then
	_G.__cfg_tasks_registered = true
	overseer.register_template({ name = "cmake", generator = cmake_provider })
	overseer.register_template({ name = "go", generator = go_provider })
	overseer.register_template({ name = "pytest", generator = pytest_provider, condition = { filetype = { "python" } } })
	for _, t in ipairs(file_templates) do
		overseer.register_template(t)
	end
end

---------------------------------------------------------------------------
-- Keymaps
---------------------------------------------------------------------------
local function last_task()
	local tasks = overseer.list_tasks({ sort = require("overseer.task_list").default_sort })
	return tasks[1]
end

local function with_last(fn)
	return function()
		local t = last_task()
		if not t then return vim.notify("No tasks yet. <leader>oc runs a command, <leader>or a template", vim.log.levels.INFO) end
		fn(t)
	end
end

map("n", "<leader>oc", function()
	vim.ui.input({ prompt = "Run: ", completion = "shellcmd" }, function(cmd)
		if cmd and vim.trim(cmd) ~= "" then vim.cmd("OverseerShell " .. cmd) end
	end)
end, "Run shell command")
map("n", "<leader>or", "<cmd>OverseerRun<CR>", "Run task template")
map("n", "<leader>ot", "<cmd>OverseerToggle! bottom<CR>", "Task list")
map("n", "<leader>oa", "<cmd>OverseerTaskAction<CR>", "Task action")
map("n", "<leader>oo", with_last(function(t) t:open_output("float") end), "Output of last task")
map("n", "<leader>ol", with_last(function(t) overseer.run_action(t, "restart") end), "Re-run last task")
map("n", "<leader>oq", with_last(function(t) overseer.run_action(t, "open output in quickfix") end), "Last task output -> quickfix")
