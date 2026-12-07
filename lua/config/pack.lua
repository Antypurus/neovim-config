-- Plugin loading with two backends:
--   online  -> vim.pack (built in from 0.12). Uses git, pins revisions in
--              nvim-pack-lock.json and writes pack-manifest.json for offline use.
--   offline -> plain :packadd from a vendored dir. No git and no network.
--              scripts/offline.lua fills that dir from downloaded archives.
-- Plugin config modules call `require("config.pack").has(name)` and skip
-- themselves when the plugin is missing, so a partial install still starts.

local machine = require("config.machine")
local spec = require("config.plugins.spec")

local M = {}

-- Survives :ConfigReload (only modules under `config.` get unloaded).
_G.__cfg_pack = _G.__cfg_pack or { loaded = {}, missing = {}, themes = {}, deferred = {} }
local state = _G.__cfg_pack

function M.name_of(s)
	return s.name or s.src:gsub("%.git$", ""):match("([^/]+)$")
end

function M.has(name) return state.loaded[name] == true end

function M.missing() return vim.tbl_keys(state.missing) end

local function in_rtp(path)
	for _, p in ipairs(vim.api.nvim_list_runtime_paths()) do
		if p == path then return true end
	end
	return false
end

--- Colorscheme plugins: installed, but only put on 'rtp' when asked for.
--- `packadd!` = add to 'rtp' without sourcing plugin/ files (colors/ is all a theme needs).
function M.load_theme(name)
	local path = state.themes[name]
	if not path then return false end
	if not in_rtp(path) then vim.cmd.packadd({ name, bang = true }) end
	return true
end

--- name -> path of every installed theme plugin.
function M.themes() return state.themes end

--- Plugins marked `data = { lazy = true }` in the spec are installed (and
--- downloaded for offline boxes) but not loaded at startup. Their config module
--- calls this when it actually wants them. It does a full packadd, so plugin/
--- files run.
function M.load(name)
	if state.loaded[name] then return true end
	local path = state.deferred[name]
	if not path then return false end
	vim.cmd.packadd(name)
	state.loaded[name] = true
	return true
end

--- Installed on disk (loaded or not).
function M.installed(name) return state.loaded[name] or state.deferred[name] ~= nil end

local function is_lazy(s) return type(s.data) == "table" and s.data.lazy == true end
local function eager_specs() return vim.tbl_filter(function(s) return not is_lazy(s) end, spec.plugins) end
local function lazy_specs() return vim.tbl_filter(is_lazy, spec.plugins) end

local function setup_offline()
	local dir = vim.fs.normalize(machine.pack_dir)
	-- dir = <root>/pack/<group>/opt -> make sure <root> is on 'packpath'.
	local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(dir)))
	if not vim.tbl_contains(vim.opt.packpath:get(), root) then vim.opt.packpath:prepend(root) end

	local starting = vim.v.vim_did_enter == 0
	for _, s in ipairs(lazy_specs()) do
		local name = M.name_of(s)
		local path = vim.fs.joinpath(dir, name)
		if vim.uv.fs_stat(path) then
			state.deferred[name] = path
		else
			state.missing[name] = true
		end
	end
	for _, s in ipairs(eager_specs()) do
		local name = M.name_of(s)
		local path = vim.fs.joinpath(dir, name)
		if vim.uv.fs_stat(path) then
			if not in_rtp(path) then
				-- During startup `packadd!` only extends 'rtp'. Nvim sources the
				-- plugin/ files itself right after init.lua. Later (reload, or a
				-- plugin installed mid-session) do a full packadd.
				vim.cmd.packadd({ name, bang = starting })
			end
			state.loaded[name] = true
			state.missing[name] = nil
		else
			state.missing[name] = true
		end
	end

	for _, s in ipairs(spec.themes or {}) do
		local name = M.name_of(s)
		local path = vim.fs.joinpath(dir, name)
		if vim.uv.fs_stat(path) then state.themes[name] = path end
	end

	if next(state.missing) and not state.warned then
		state.warned = true
		vim.schedule(function()
			vim.notify(
				("Offline: %d plugin(s) not installed: %s\nRun `nvim -l scripts/offline.lua status` for details."):format(
					#M.missing(),
					table.concat(M.missing(), ", ")
				),
				vim.log.levels.WARN
			)
		end)
	end
end

local function setup_online()
	local group = vim.api.nvim_create_augroup("config.pack", { clear = true })
	-- Keep pack-manifest.json (used by the offline boxes) in sync with the
	-- lockfile whenever vim.pack installs/updates/removes something.
	vim.api.nvim_create_autocmd("PackChanged", {
		group = group,
		callback = function()
			if state.manifest_pending then return end
			state.manifest_pending = true
			-- vim.pack writes the lockfile only after the whole batch finishes,
			-- so retry for a while until the lockfile has caught up.
			local tries = 0
			local function attempt()
				tries = tries + 1
				local ok, err = pcall(function() require("config.offline").write_manifest() end)
				if ok then
					state.manifest_pending = false
				elseif tries < 10 then
					vim.defer_fn(attempt, 1000)
				else
					state.manifest_pending = false
					vim.notify("pack-manifest.json: " .. tostring(err), vim.log.levels.WARN)
				end
			end
			vim.defer_fn(attempt, 1000)
		end,
	})

	vim.pack.add(eager_specs(), { confirm = false })
	for _, s in ipairs(eager_specs()) do
		state.loaded[M.name_of(s)] = true
	end
	-- Lazy plugins: install, but `load` only records the path.
	vim.pack.add(lazy_specs(), {
		confirm = false,
		load = function(p) state.deferred[p.spec.name] = p.path end,
	})
	-- Themes: install, but `load` only records the path (nothing goes on 'rtp').
	vim.pack.add(spec.themes or {}, {
		confirm = false,
		load = function(p) state.themes[p.spec.name] = p.path end,
	})
end

--- Plugins in any `pack/*/start/` on 'packpath' get auto-loaded by Neovim
--- itself, outside this config. Leftovers from old managers (packer, manual
--- installs) shadow our modules and slow startup, so report them.
function M.foreign_start_plugins()
	return vim.fn.globpath(vim.o.packpath, "pack/*/start/*", false, true)
end

local function warn_foreign()
	local found = M.foreign_start_plugins()
	if #found == 0 then return end
	local roots = {}
	for _, p in ipairs(found) do
		roots[vim.fs.dirname(p)] = (roots[vim.fs.dirname(p)] or 0) + 1
	end
	local lines = { "Auto-loaded plugins outside this config (they can shadow config plugins). Move them away:" }
	for root, n in pairs(roots) do
		lines[#lines + 1] = ("  %s  (%d)"):format(root, n)
	end
	vim.notify(table.concat(lines, "\n"), vim.log.levels.WARN)
end

function M.setup()
	if not state.checked_foreign then
		state.checked_foreign = true
		vim.api.nvim_create_autocmd("UIEnter", { once = true, callback = function() vim.defer_fn(warn_foreign, 200) end })
	end

	if machine.offline then
		setup_offline()
	else
		setup_online()
	end

	vim.api.nvim_create_user_command("PackUpdate", function()
		if machine.offline then
			vim.notify("Offline mode: update by installing new archives (scripts/offline.lua)", vim.log.levels.WARN)
			return
		end
		vim.pack.update()
	end, { desc = "Update plugins (online only)" })

	vim.api.nvim_create_user_command("PackStatus", function()
		local lines = { ("mode: %s"):format(machine.offline and "offline (" .. machine.pack_dir .. ")" or "online (vim.pack)") }
		for _, s in ipairs(spec.plugins) do
			local name = M.name_of(s)
			local mark = M.has(name) and "✓" or state.deferred[name] and "◌" or "✗"
			lines[#lines + 1] = ("  %s %s%s"):format(mark, name, is_lazy(s) and " (on demand)" or "")
		end
		for _, s in ipairs(spec.themes or {}) do
			local name = M.name_of(s)
			lines[#lines + 1] = ("  %s %s (theme)"):format(state.themes[name] and "✓" or "✗", name)
		end
		local foreign = M.foreign_start_plugins()
		if #foreign > 0 then
			lines[#lines + 1] = ("foreign auto-loaded plugins (%d), move these out of 'packpath':"):format(#foreign)
			for _, p in ipairs(foreign) do
				lines[#lines + 1] = "  " .. p
			end
		end
		vim.notify(table.concat(lines, "\n"))
	end, { desc = "Show plugin status" })
end

return M
