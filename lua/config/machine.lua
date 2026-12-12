-- Per-machine settings. Reads `local.lua` next to init.lua. That file is
-- gitignored, so each machine keeps its own copy (see local.lua.example).
-- The environment variable NVIM_OFFLINE=1 also turns offline mode on.

local defaults = {
	-- true: never touch the network. Plugins are loaded from `pack_dir`
	-- (installed by scripts/offline.lua). false: plugins are managed by vim.pack.
	offline = false,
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

return cfg
