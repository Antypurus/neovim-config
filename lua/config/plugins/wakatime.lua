-- Time tracking (WakaTime), per machine.
--   On by default on online machines and off on offline ones. Override in
--   local.lua with `time_tracking = true|false`. (It sends file/project names
--   to wakatime.com, or to `api_url` in ~/.wakatime.cfg, e.g. a self-hosted
--   Wakapi. Think twice before enabling it on work machines.)
--   Loaded after startup, so it never adds to startup time.
--
--   First time: :WakaTimeApiKey (key is stored in ~/.wakatime.cfg, not in this repo).
--   <leader>tw  time coded today (also shown in the statusline)
local machine = require("config.machine")
local pack = require("config.pack")
local util = require("config.util")

local enabled = machine.time_tracking
if enabled == nil then enabled = not machine.offline end
if not enabled or not pack.installed("vim-wakatime") then return end

-- Don't let the plugin redraw the screen or set its own statusline. We show the
-- total ourselves (below).
vim.g.wakatime_ScreenRedraw = 0

util.lazy("wakatime", "UIEnter", function()
	vim.defer_fn(function() pack.load("vim-wakatime") end, 1000)
end)

util.map("n", "<leader>tw", "<cmd>WakaTimeToday<CR>", "Time coded today")

---------------------------------------------------------------------------
-- Statusline: "⏱ 3 hrs 12 mins" today. Refreshed off the main loop every 5
-- minutes. Nothing runs while typing. Blank until the first refresh finishes,
-- or when wakatime-cli or the API key is missing.
---------------------------------------------------------------------------
_G.__cfg_wakatime_today = _G.__cfg_wakatime_today or ""

local function refresh()
	local cli = vim.fn.exepath("wakatime-cli")
	if cli == "" then
		local managed = vim.fs.joinpath(vim.uv.os_homedir(), ".wakatime")
		for name in vim.fs.dir(managed) do
			if name:match("^wakatime%-cli") then cli = vim.fs.joinpath(managed, name) end
		end
	end
	if cli == "" then return end
	vim.system({ cli, "--today" }, { text = true }, function(r)
		local out = r.code == 0 and vim.trim(r.stdout or "") or ""
		_G.__cfg_wakatime_today = out ~= "" and ("⏱ " .. out:gsub(" ?%b()", "")) or ""
		vim.schedule(function() vim.cmd.redrawstatus() end)
	end)
end

if not _G.__cfg_wakatime_timer then
	local timer = vim.uv.new_timer()
	_G.__cfg_wakatime_timer = timer
	timer:start(5000, 5 * 60 * 1000, vim.schedule_wrap(refresh))
end

--- For the statusline (config/plugins/mini.lua).
_G.__cfg_wakatime_status = function() return _G.__cfg_wakatime_today end
