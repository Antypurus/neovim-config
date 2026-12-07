-- Colorscheme: the last picked theme is restored at startup (only that one
-- theme plugin is loaded). <leader>tc / :Themes opens the picker. It previews
-- live as you move, <CR> keeps the theme and saves it for next time, <Esc>
-- restores the previous theme.
--
-- The choice is stored per machine in stdpath("state")/theme.json (not in the
-- repo), so home and work can use different themes.
local pack = require("config.pack")
local spec = require("config.plugins.spec")

local M = {}

local store = vim.fs.joinpath(vim.fn.stdpath("state"), "theme.json")

local function read_saved()
	local f = io.open(store, "r")
	if not f then return nil end
	local ok, t = pcall(vim.json.decode, f:read("*a"))
	f:close()
	return ok and type(t) == "table" and t.plugin and t.name and t or nil
end

local function save(plugin, name)
	vim.fn.mkdir(vim.fs.dirname(store), "p")
	local f = io.open(store, "w")
	if f then
		f:write(vim.json.encode({ plugin = plugin, name = name }))
		f:close()
	end
end

--- Load `plugin` onto 'rtp' (if needed) and apply colorscheme `name`.
function M.apply(plugin, name)
	if plugin and not pack.load_theme(plugin) then return false end
	return (pcall(vim.cmd.colorscheme, name))
end

--- Which theme plugin a colors/ file belongs to.
local function plugin_of(file)
	file = vim.fs.normalize(file)
	for name, path in pairs(pack.themes()) do
		local p = vim.fs.normalize(path) .. "/"
		if file:sub(1, #p) == p then return name end
	end
end

function M.pick()
	-- Put every installed theme on 'rtp' (colors/ only, no plugin code runs),
	-- so the picker can list and preview them.
	for name in pairs(pack.themes()) do
		pack.load_theme(name)
	end
	Snacks.picker.colorschemes({
		title = "Themes",
		-- Keep snacks' default layout for this picker: live preview needs the
		-- preview pane, and it also shows sample code in the new colors.
		-- Only themes from the theme list, not Neovim's built-in ones.
		transform = function(item) return plugin_of(item.file) ~= nil end,
		confirm = function(picker, item)
			picker.preview.state.colorscheme = nil -- don't restore the old one on close
			picker:close()
			if not item then return end
			vim.schedule(function()
				local plugin = plugin_of(item.file)
				if M.apply(plugin, item.text) then
					save(plugin, item.text)
					vim.notify("Theme: " .. item.text)
				end
			end)
		end,
	})
end

-- Startup / reload: saved theme -> default theme -> builtin fallback.
local saved = read_saved()
local d = spec.default_theme
if not (saved and M.apply(saved.plugin, saved.name)) and not M.apply(d.plugin, d.name) then
	vim.cmd.colorscheme("habamax")
end

local map = require("config.util").map
if pack.has("snacks.nvim") then
	map("n", "<leader>tc", M.pick, "Theme picker")
	vim.api.nvim_create_user_command("Themes", M.pick, { desc = "Pick a theme (saved for next start)" })
end

return M
