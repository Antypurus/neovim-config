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

--- Previewer: apply the hovered theme live (restored on cancel, as in snacks'
--- own colorscheme previewer), but show YOUR buffer, at your cursor, instead
--- of the theme's source file. Falls back to that file when you weren't in a
--- normal file buffer (empty buffer, terminal, ...).
local function preview_in(origin)
	return function(ctx)
		local state = ctx.preview.state
		if not state.colorscheme then
			state.colorscheme = vim.g.colors_name or "default"
			state.background = vim.o.background
			ctx.preview.win:on("WinClosed", function()
				vim.schedule(function()
					if not state.colorscheme then return end -- confirmed: keep the new one
					vim.cmd.colorscheme(state.colorscheme)
					vim.o.background = state.background
				end)
			end, { win = true })
		end
		vim.schedule(function() pcall(vim.cmd.colorscheme, ctx.item.text) end)

		if not (origin and vim.api.nvim_buf_is_valid(origin.buf)) then return Snacks.picker.preview.file(ctx) end
		if ctx.preview.state.shown_origin ~= origin.buf then
			ctx.preview.state.shown_origin = origin.buf
			ctx.preview:set_buf(origin.buf)
			local win = ctx.preview.win.win
			if win and vim.api.nvim_win_is_valid(win) then
				pcall(vim.api.nvim_win_set_cursor, win, origin.cursor)
				vim.api.nvim_win_call(win, function() vim.cmd("normal! zz") end)
			end
		end
		ctx.preview:set_title(("%s — %s"):format(ctx.item.text, origin.name))
	end
end

function M.pick()
	-- The buffer to preview themes on: the one you're in, if it's a normal file.
	local buf = vim.api.nvim_get_current_buf()
	local empty = vim.api.nvim_buf_line_count(buf) == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
	local origin = nil
	if vim.bo[buf].buftype == "" and not empty then
		local name = vim.api.nvim_buf_get_name(buf)
		origin = {
			buf = buf,
			cursor = vim.api.nvim_win_get_cursor(0),
			name = name ~= "" and vim.fn.fnamemodify(name, ":t") or "[No Name]",
		}
	end

	-- Put every installed theme on 'rtp' (colors/ only, no plugin code runs),
	-- so the picker can list and preview them.
	for name in pairs(pack.themes()) do
		pack.load_theme(name)
	end
	Snacks.picker.colorschemes({
		title = "Themes",
		preview = preview_in(origin),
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
