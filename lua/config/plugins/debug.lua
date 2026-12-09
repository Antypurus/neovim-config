-- Debugging: nvim-dap + nvim-dap-view, loaded on the first debug keypress.
--   C/C++/Rust: codelldb (preferred) or lldb-dap (ships with LLVM/Xcode).
--   Python:     debugpy (`pip install debugpy` in the env you debug with).
--   Go:         delve (`go install github.com/go-delve/delve/cmd/dlv@latest`).
-- Project .vscode/launch.json files are picked up automatically by nvim-dap.
-- Rust: <S-F5> in a Rust file (no session running) opens rustaceanvim's
-- debuggables: pick a binary/test/example, it runs the cargo build, then debugs.
-- <leader>cD does the same. "Attach to process" is in the list as well.
-- <Esc><Esc> closes the debug panel and the program's output, like the build
-- panel (double-tap detected in config/keymaps.lua, M.close_output below).
local pack = require("config.pack")
if not pack.has("nvim-dap") then return end

local M = {}
local map = require("config.util").map
local debuggers = require("config.debuggers")
local exe = debuggers.exe
local is_win = vim.fn.has("win32") == 1

--- Is this buffer where a debugged program's output is shown? Either its
--- terminal (runInTerminal) or the [dap-output] buffer (internalConsole).
function M.is_output_buf(buf)
	if vim.bo[buf].filetype == "dap-output" then return true end
	return vim.bo[buf].buftype == "terminal"
		and (vim.bo[buf].filetype == "dap-view-term" or vim.api.nvim_buf_get_name(buf):find("[dap-terminal]", 1, true) ~= nil)
end

---------------------------------------------------------------------------
-- Program output window (internalConsole sessions).
-- The adapter reports the program's stdout/stderr and its own messages
-- ("Running initCommands", source maps, ...) as output events of different
-- categories. Program output goes to [dap-output], full width above the debug
-- panel, the same place the Windows terminal sits. Debugger messages stay in
-- the panel's REPL. A new session starts with a clean buffer.
---------------------------------------------------------------------------
local output = { buf = nil, pending = "" }

local function output_buf()
	if not (output.buf and vim.api.nvim_buf_is_valid(output.buf)) then
		output.buf = vim.api.nvim_create_buf(false, true)
		pcall(vim.api.nvim_buf_set_name, output.buf, "[dap-output]")
		vim.bo[output.buf].filetype = "dap-output"
		vim.bo[output.buf].bufhidden = "hide"
		vim.bo[output.buf].modifiable = false
	end
	return output.buf
end

local function output_win()
	if not output.buf then return nil end
	for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
		if vim.api.nvim_win_get_buf(w) == output.buf then return w end
	end
end

--- Show the output window (without taking focus): above the debug panel when
--- it's open, else at the bottom.
local function show_output()
	if output_win() then return output_win() end
	local cur = vim.api.nvim_get_current_win()
	local ok, st = pcall(require, "dap-view.state")
	local panel = ok and st.winnr and vim.api.nvim_win_is_valid(st.winnr) and st.winnr or nil
	local win
	if panel then
		-- nvim_win_call restores the previous window afterwards: grab the new
		-- split from inside the call. Then size it at the editor's expense, not
		-- the panel's: pin the panel's height while resizing ('equalalways'
		-- would otherwise rebalance every window).
		local panel_h = vim.api.nvim_win_get_height(panel)
		vim.api.nvim_win_call(panel, function()
			vim.cmd("aboveleft split")
			win = vim.api.nvim_get_current_win()
		end)
		local fix = vim.wo[panel].winfixheight
		vim.api.nvim_win_set_height(panel, panel_h)
		vim.wo[panel].winfixheight = true
		vim.api.nvim_win_set_height(win, math.floor(vim.o.lines * 0.25))
		vim.wo[panel].winfixheight = fix
	else
		vim.cmd("botright " .. math.floor(vim.o.lines * 0.25) .. "split")
		win = vim.api.nvim_get_current_win()
	end
	vim.api.nvim_win_set_buf(win, output_buf())
	vim.wo[win].number, vim.wo[win].relativenumber, vim.wo[win].signcolumn = false, false, "no"
	vim.wo[win].winbar = " Program output"
	if vim.api.nvim_win_is_valid(cur) then vim.api.nvim_set_current_win(cur) end
	return win
end

--- Append text from an output event (it may end mid-line).
local function append_output(text)
	local buf = output_buf()
	local lines = vim.split(output.pending .. text:gsub("\r\n", "\n"), "\n", { plain = true })
	output.pending = table.remove(lines) -- last piece has no newline yet
	if #lines == 0 then return end
	vim.bo[buf].modifiable = true
	local empty = vim.api.nvim_buf_line_count(buf) == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
	vim.api.nvim_buf_set_lines(buf, empty and 0 or -1, -1, false, lines)
	vim.bo[buf].modifiable = false
	local win = show_output()
	if win ~= vim.api.nvim_get_current_win() then
		pcall(vim.api.nvim_win_set_cursor, win, { vim.api.nvim_buf_line_count(buf), 0 }) -- follow the tail
	end
end

local function flush_output()
	if output.pending ~= "" then append_output("\n") end
end

local function reset_output()
	output.pending = ""
	if output.buf and vim.api.nvim_buf_is_valid(output.buf) then
		vim.bo[output.buf].modifiable = true
		vim.api.nvim_buf_set_lines(output.buf, 0, -1, false, {})
		vim.bo[output.buf].modifiable = false
	end
end

--- <Esc><Esc>: close the dap-view panel and the program's output terminal.
--- Only hides windows: a running program keeps running, and <leader>dv brings
--- the view back. Never closes the last window of the tab.
function M.close_output()
	if package.loaded["dap-view"] then pcall(require("dap-view").close, true) end
	for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
		if M.is_output_buf(vim.api.nvim_win_get_buf(w)) and #vim.api.nvim_tabpage_list_wins(0) > 1 then
			pcall(vim.api.nvim_win_close, w, false)
		end
	end
end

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
		local panel_size = is_win and 0.35 or 0.25
		view.setup({
			winbar = { controls = { enabled = true } },
			windows = {
				-- The program's terminal goes above the panel instead of beside it, so
				-- it gets the full width: text a terminal has printed never reflows,
				-- so output written at half width stays wrapped there. The two now
				-- share the height, so give the bottom area more of it on Windows,
				-- where Rust programs always run in a terminal (see rust.lua).
				size = panel_size,
				terminal = { position = "above", size = 0.5 },
			},
		})
		d.listeners.before.attach["config.dap-view"] = view.open
		d.listeners.before.launch["config.dap-view"] = view.open
		-- Wrapped: dap passes the session as the first argument, which close()
		-- would take as `hide_terminal` and hide the program's terminal too.
		-- Close only the panel, so the program's output stays readable.
		--
		-- Wait for the program's terminal (runInTerminal) to finish first: on
		-- Windows, closing dap-view's windows while that terminal's process is
		-- still being torn down (e.g. after <leader>dt on a running program)
		-- crashes Neovim (0xC0000005). Only dap's own terminals count, so an open
		-- :terminal shell never blocks this. If the program's terminal is still
		-- running after 5s, leave the panel open instead of risking the crash.
		local function dap_terminal_running()
			for _, b in ipairs(vim.api.nvim_list_bufs()) do
				if vim.bo[b].buftype == "terminal" and vim.api.nvim_buf_get_name(b):find("[dap-terminal]", 1, true) then
					local job = vim.b[b].terminal_job_id
					if job and vim.fn.jobwait({ job }, 0)[1] == -1 then return true end
				end
			end
			return false
		end
		-- On exit the panel closes and the program's output stays. Where that
		-- output is depends on the session:
		-- "internalConsole" (the default; Rust and C/C++ with lldb-dap, codelldb
		-- outside Windows): the [dap-output] window, which takes the bottom area.
		-- "integratedTerminal" (Windows codelldb, Python): its own terminal, which
		-- takes the bottom area once it has finished (below).
		local close_panel = function(session)
			local console = session and session.config and session.config.console
			if console ~= "integratedTerminal" and console ~= "externalTerminal" then
				vim.schedule(function()
					flush_output()
					view.close()
					local w = output_win()
					if w then pcall(vim.api.nvim_win_set_height, w, math.floor(vim.o.lines * panel_size)) end
				end)
				return
			end
			local deadline = vim.uv.now() + 5000
			local function try()
				if dap_terminal_running() then
					if vim.uv.now() < deadline then vim.defer_fn(try, 50) end
					return
				end
				vim.schedule(function()
					view.close()
					-- The terminal shared the bottom area with the panel: let it take the
					-- whole area now, so the output stays readable.
					for _, w in ipairs(vim.api.nvim_list_wins()) do
						if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "dap-view-term" then
							pcall(vim.api.nvim_win_set_height, w, math.floor(vim.o.lines * panel_size))
						end
					end
				end)
			end
			try()
		end
		d.listeners.before.event_terminated["config.dap-view"] = close_panel
		d.listeners.before.event_exited["config.dap-view"] = close_panel

		-- Program output -> [dap-output]. Everything else (the adapter's own
		-- messages) -> the REPL, as nvim-dap does by default.
		d.defaults.fallback.on_output = function(_, body)
			local cat = body.category
			if cat == "stdout" or cat == "stderr" then
				vim.schedule(function() append_output(body.output or "") end)
			elseif cat ~= "telemetry" then
				require("dap.repl").append(body.output or "", "$", { newline = false })
			end
		end
		d.listeners.before.launch["config.output"] = function() reset_output() end
		d.listeners.before.event_exited["config.output"] = function(_, body)
			vim.schedule(function()
				flush_output()
				local buf = output_buf()
				local has_text = vim.api.nvim_buf_line_count(buf) > 1 or vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] ~= ""
				append_output(("%s[exited with code %s]\n"):format(has_text and "\n" or "", body and body.exitCode or "?"))
			end)
		end

		-- A program that exits at once (no breakpoint hit) can make the adapter
		-- send `terminated` before its configurationDone response. nvim-dap then
		-- ends the session first, and dap-view's configurationDone listener asserts
		-- "has active session". Skip it when there is no session left.
		local cfg_done = d.listeners.after.configurationDone
		local orig = cfg_done["dap-view"]
		if orig then
			cfg_done["dap-view"] = function(...)
				if d.session() then return orig(...) end
			end
		end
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

-- <S-F5>: continue a running session, otherwise start one. In Rust buffers,
-- starting goes through rustaceanvim's debuggables (cargo build, then debug).
local function f5()
	local d = dap()
	if not d.session() and vim.bo.filetype == "rust" and vim.fn.exists(":RustLsp") == 2 then
		vim.cmd.RustLsp("debuggables")
		return
	end
	d.continue()
end
-- Shift+F5 (<F5> itself runs the project command, config/run.lua). Many
-- terminals send Shift+F5 as <F17>, so map both.
map("n", "<S-F5>", f5, "Debug: continue/start")
map("n", "<F17>", f5, "Debug: continue/start")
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

return M
