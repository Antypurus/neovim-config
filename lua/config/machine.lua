-- Per-machine settings. Reads `local.lua` next to init.lua. That file is
-- gitignored, so each machine keeps its own copy (see local.lua.example).
-- Offline mode, first match wins:
--   1. NVIM_OFFLINE=1 / NVIM_OFFLINE=0
--   2. `offline = true|false` in local.lua
--   3. on, if `scripts/offline.lua install` has run on this machine (it leaves
--      stdpath("data")/offline-install.json). So a box set up from a bundle is
--      offline without any local.lua.

local defaults = {
	-- true: never touch the network. Plugins are loaded from `pack_dir`
	-- (installed by scripts/offline.lua). false: plugins are managed by vim.pack.
	-- nil: decide from the install marker (see top of file).
	offline = nil,
	-- Where vendored plugins live. Must be a "pack/<x>/opt" dir under 'packpath'.
	pack_dir = vim.fs.joinpath(vim.fn.stdpath("data"), "site", "pack", "vendor", "opt"),
	-- Reload the config automatically whenever a file in it is saved.
	auto_reload = false,
	-- Terminal font has Nerd Font glyphs.
	nerd_font = true,
	-- WakaTime time tracking. nil = on when online, off when offline.
	time_tracking = nil,
	-- Discord Rich Presence. nil = on when online, off when offline.
	discord = nil,
	-- Images/diagrams drawn in the terminal (kitty graphics protocol).
	-- nil = detect (Ghostty, kitty, rex, WezTerm), false = off, true = force on.
	images = nil,
	-- Path to codelldb if it's not on PATH (e.g. extracted from the VS Code vsix).
	codelldb = nil,
}

local cfg = vim.deepcopy(defaults)

local path = vim.fs.joinpath(vim.fn.stdpath("config"), "local.lua")
if vim.uv.fs_stat(path) then
	local ok, user = pcall(dofile, path)
	if ok and type(user) == "table" then
		cfg = vim.tbl_deep_extend("force", cfg, user)
	elseif not ok then
		vim.schedule(function() vim.notify("local.lua: " .. tostring(user), vim.log.levels.ERROR) end)
	end
end

local env = vim.env.NVIM_OFFLINE
if env and env ~= "" then cfg.offline = env ~= "0" end

--- Left by `scripts/offline.lua install`.
cfg.offline_marker = vim.fs.joinpath(vim.fn.stdpath("data"), "offline-install.json")
if cfg.offline == nil then cfg.offline = vim.uv.fs_stat(cfg.offline_marker) ~= nil end

return cfg
