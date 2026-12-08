-- Debugging: nvim-dap + nvim-dap-view, loaded on the first debug keypress.
--   C/C++/Rust: codelldb (preferred) or lldb-dap (ships with LLVM/Xcode).
--   Python:     debugpy (`pip install debugpy` in the env you debug with).
--   Go:         delve (`go install github.com/go-delve/delve/cmd/dlv@latest`).
-- Project .vscode/launch.json files are picked up automatically by nvim-dap.
-- Rust: <F5> in a Rust file (no session running) opens rustaceanvim's
-- debuggables: pick a binary/test/example, it runs the cargo build, then debugs.
-- <leader>cD does the same. "Attach to process" is in the list as well.
local pack = require("config.pack")
if not pack.has("nvim-dap") then return end

local map = require("config.util").map
local debuggers = require("config.debuggers")
local exe = debuggers.exe
local is_win = vim.fn.has("win32") == 1

local ready = false -- module-local: re-run after :ConfigReload
local function dap()
	local d = require("dap")
	if ready then return d end
	ready = true

	-- Adapters ---------------------------------------------------------------
	for name, adapter in pairs(debuggers.adapters()) do
		d.adapters[name] = adapter
	end

	local python = exe("python3") or exe("python") or "python"
	d.adapters.debugpy = { type = "executable", command = python, args = { "-m", "debugpy.adapter" } }

	local dlv = exe("dlv")
	if dlv then
		d.adapters.delve = {
			type = "server",
			port = "${port}",
			executable = { command = dlv, args = { "dap", "-l", "127.0.0.1:${port}" }, detached = not is_win },
		}
	end

	-- Configurations ---------------------------------------------------------
	local native = debuggers.native()
	if native then
		local program = function()
			return vim.fn.input({ prompt = "Executable: ", default = vim.fn.getcwd() .. "/", completion = "file" })
		end
		local args = function()
			local a = vim.fn.input("Arguments: ")
			return a == "" and {} or vim.split(a, " +", { trimempty = true })
		end
		local cfgs = {
			{ name = "Launch", type = native, request = "launch", program = program, args = args, cwd = "${workspaceFolder}", stopOnEntry = false },
			{ name = "Attach to process", type = native, request = "attach", pid = function() return require("dap.utils").pick_process() end },
		}
		d.configurations.c, d.configurations.cpp = cfgs, cfgs

		-- Rust: rustaceanvim appends the crate's binaries/tests to this list when
		-- rust-analyzer attaches. Add attach once, without dropping its entries.
		d.configurations.rust = d.configurations.rust or {}
		local has_attach = vim.iter(d.configurations.rust):any(function(c) return c.request == "attach" end)
		if not has_attach then
			table.insert(d.configurations.rust, {
				name = "Attach to process",
				type = native,
				request = "attach",
				pid = function() return require("dap.utils").pick_process() end,
			})
		end
	end

	if dlv then
		d.configurations.go = {
			{ name = "Debug package", type = "delve", request = "launch", program = "${fileDirname}" },
			{ name = "Debug test (package)", type = "delve", request = "launch", mode = "test", program = "${fileDirname}" },
			{ name = "Attach to process", type = "delve", request = "attach", mode = "local", processId = function() return require("dap.utils").pick_process() end },
		}
	end

	d.configurations.python = {
		{
			name = "Launch file",
			type = "debugpy",
			request = "launch",
			program = "${file}",
			console = "integratedTerminal",
			pythonPath = function()
				local venv = vim.env.VIRTUAL_ENV or vim.env.CONDA_PREFIX
				if venv then return vim.fs.joinpath(venv, is_win and "Scripts/python.exe" or "bin/python") end
				return python
			end,
		},
	}

	-- UI ---------------------------------------------------------------------
	if pack.has("nvim-dap-view") then
		local view = require("dap-view")
		view.setup({ winbar = { controls = { enabled = true } } })
		d.listeners.before.attach["config.dap-view"] = view.open
		d.listeners.before.launch["config.dap-view"] = view.open
		d.listeners.before.event_terminated["config.dap-view"] = view.close
		d.listeners.before.event_exited["config.dap-view"] = view.close
	end

	vim.fn.sign_define("DapBreakpoint", { text = "●", texthl = "DiagnosticError" })
	vim.fn.sign_define("DapBreakpointCondition", { text = "◆", texthl = "DiagnosticWarn" })
	vim.fn.sign_define("DapStopped", { text = "▶", texthl = "DiagnosticOk", linehl = "Visual" })
	return d
end

local D = function(fn, ...)
	local args = { ... }
	return function() dap()[fn](unpack(args)) end
end

-- <F5>: continue a running session, otherwise start one. In Rust buffers,
-- starting goes through rustaceanvim's debuggables (cargo build, then debug).
local function f5()
	local d = dap()
	if not d.session() and vim.bo.filetype == "rust" and vim.fn.exists(":RustLsp") == 2 then
		vim.cmd.RustLsp("debuggables")
		return
	end
	d.continue()
end
map("n", "<F5>", f5, "Debug: continue/start")
map("n", "<F9>", D("toggle_breakpoint"), "Debug: toggle breakpoint")
map("n", "<F10>", D("step_over"), "Debug: step over")
map("n", "<F11>", D("step_into"), "Debug: step into")
map("n", "<S-F11>", D("step_out"), "Debug: step out")
map("n", "<leader>dc", f5, "Continue/start")
map("n", "<leader>db", D("toggle_breakpoint"), "Toggle breakpoint")
map("n", "<leader>dB", function() dap().set_breakpoint(vim.fn.input("Condition: ")) end, "Conditional breakpoint")
map("n", "<leader>dl", D("run_last"), "Run last")
map("n", "<leader>dr", D("restart"), "Restart")
map("n", "<leader>dt", D("terminate"), "Terminate")
map("n", "<leader>dC", D("run_to_cursor"), "Run to cursor")
map({ "n", "x" }, "<leader>de", function()
	dap()
	require("dap.ui.widgets").hover()
end, "Evaluate expression")
map("n", "<leader>dv", function()
	dap()
	if pack.has("nvim-dap-view") then require("dap-view").toggle() end
end, "Toggle debug view")
