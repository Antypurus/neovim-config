-- Discord Rich Presence (cord.nvim), per machine.
--   On by default on online machines and off on offline ones. Override in
--   local.lua with `discord = true|false`.
--   Loaded a second after startup, so it never adds to startup time. The work
--   happens in cord's own server process: Neovim only sends a small message
--   when the buffer changes (debounced), never while typing.
--
--   First run: cord downloads its server binary (pinned to the plugin version)
--   into stdpath("data")/cord/bin. Offline machines never download it: copy
--   that file over by hand if you really want presence there.
--   Discord can start before or after Neovim, since cord reconnects every 5 s.
--
--   <leader>tp  hide/show presence (e.g. while working on something private)
--   :Cord status | restart | update | health
local machine = require("config.machine")
local pack = require("config.pack")
local util = require("config.util")

local enabled = machine.discord
if enabled == nil then enabled = not machine.offline end
if not enabled or not pack.installed("cord.nvim") then return end

-- Start it ourselves (below) instead of when the plugin file is sourced, so it
-- happens once with our options, and a config reload doesn't start it again.
vim.g.cord_defer_startup = true

local opts = {
	editor = { tooltip = "Neovim" },
	display = { theme = "default", flavor = "dark" },
	idle = { timeout = 5 * 60 * 1000 }, -- "Idling" after 5 minutes
	advanced = {
		server = {
			-- Online: fetch the release binary that matches the plugin version.
			-- Offline: never touch the network.
			update = machine.offline and "none" or "fetch",
		},
		-- Discord started after Neovim, or restarted: pick it up again.
		discord = { reconnect = { enabled = true, interval = 5000, initial = true } },
	},
}

util.lazy("discord", "UIEnter", function()
	vim.defer_fn(function()
		if _G.__cfg_discord_started then return end
		_G.__cfg_discord_started = true
		pack.load("cord.nvim")
		require("cord").setup(opts)
	end, 1000)
end)

util.map("n", "<leader>tp", "<cmd>Cord presence toggle<CR>", "Toggle Discord presence")
