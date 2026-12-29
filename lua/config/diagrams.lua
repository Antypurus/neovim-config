-- Diagrams: Mermaid, PlantUML (UML), Graphviz and SVG.
--
-- Inline, in Markdown (terminals with the kitty graphics protocol: Ghostty,
-- kitty, rex, WezTerm). snacks.image draws these fenced blocks as images
-- under the code, and updates them as you type:
--   ```mermaid   (needs mmdc)
--   ```plantuml / ```puml / ```uml   (needs plantuml)
--   ```dot / ```graphviz   (needs Graphviz)
--   ```svg   and ![](file.svg) links (rsvg-convert, else ImageMagick)
--   plus $math$ / $$math$$ (LaTeX) and ![images](...)
-- Every image needs ImageMagick (magick), which snacks uses to read sizes.
--
-- Preview, anywhere: <leader>cv on a diagram opens it in a split on the right
-- and redraws it on every save. "A diagram" is:
--   * a whole .puml/.plantuml/.mmd/.mermaid/.dot/.gv/.svg file (.svg files
--     stay editable XML; the split is the live render)
--   * an <svg> element under the cursor in HTML / JSX / TSX / Vue
--   * the fenced block under the cursor in Markdown
--   * @startuml ... @enduml under the cursor in any file, also inside comments
--     (// /// # -- * prefixes are stripped), e.g. a sequence diagram in a doc comment
-- The split shows an image where the terminal can, else text art (PlantUML
-- -tutxt, mermaid-ascii), else the diagram opens in the system image viewer.
--
--   <leader>cv  preview diagram under cursor (again: close)
--   <leader>cV  open it in the system viewer (svg: full quality, zoom)
--   <leader>ti  toggle inline images in this buffer
--   :Diagram [preview|open|text]
--
-- Per machine (local.lua): `images = false` turns inline images off, `true`
-- forces them on (when detection fails, e.g. inside some multiplexers).
-- Tools: `nvim -l scripts/offline.lua tools` installs plantuml and mermaid-ascii
-- (also on offline boxes). mmdc, Graphviz and ImageMagick come from the
-- package manager: brew install imagemagick graphviz librsvg; npm i -g @mermaid-js/mermaid-cli
local M = {}

local R = require("config.diagram_render")
local machine = require("config.machine")
local util = require("config.util")

local cache_dir = vim.fs.joinpath(vim.fn.stdpath("cache"), "diagrams")
local script = vim.fs.joinpath(vim.fn.stdpath("config"), "scripts", "render-diagram.lua")

vim.filetype.add({
	extension = { puml = "plantuml", plantuml = "plantuml", pu = "plantuml", iuml = "plantuml", wsd = "plantuml" },
})

---------------------------------------------------------------------------
-- Terminal graphics
---------------------------------------------------------------------------

--- Can this terminal show images (kitty graphics protocol)? Env vars only:
--- no terminal query, so it costs nothing at startup.
function M.graphics()
	if machine.images ~= nil then return machine.images end
	local e = vim.env
	if e.KITTY_WINDOW_ID or e.GHOSTTY_RESOURCES_DIR or e.WEZTERM_PANE then return true end
	local tp, term = (e.TERM_PROGRAM or ""):lower(), (e.TERM or ""):lower()
	return tp == "ghostty" or tp == "rex" or tp == "wezterm" or term:find("kitty") ~= nil or term:find("ghostty") ~= nil
end

local function have_magick() return vim.fn.executable("magick") == 1 or (vim.fn.has("win32") == 0 and vim.fn.executable("convert") == 1) end

-- rex is built on libghostty but snacks doesn't know its name yet: treat it as
-- Ghostty (inline placeholders). `images = false` in local.lua if it misbehaves.
if M.graphics() and (vim.env.TERM_PROGRAM or ""):lower() == "rex" and not vim.env.SNACKS_GHOSTTY then
	vim.env.SNACKS_GHOSTTY = "true"
end

--- snacks.setup({ image = ... }) (config/plugins/snacks.lua).
function M.snacks_image()
	if not M.graphics() then return { enabled = false } end
	return {
		enabled = true,
		doc = { inline = true, float = true, max_width = 100, max_height = 40 },
		math = { enabled = true },
		convert = { notify = false }, -- a half-typed diagram is not an error
	}
end

-- Inline rendering only in prose files. snacks also scans html/css/js/tsx for
-- image URLs, which would cost a tree-sitter pass per edit in code buffers.
_G.__cfg_image_doc_fts = { markdown = true, tex = true, plaintex = true, typst = true, norg = true }

--- Extend snacks.image (once per session; its modules exist from the first
--- BufReadPre):
---  * PlantUML / Graphviz block -> png through scripts/render-diagram.lua
---    (snacks has no hook for new converters, so add to its table directly;
---    if a snacks update renames it, those two kinds just stay as text)
---  * the per-buffer off switch (<leader>ti) and the filetype allow-list
local function patch_snacks()
	if _G.__cfg_image_patched or not package.loaded["snacks.image"] then return end
	_G.__cfg_image_patched = true

	local doc = require("snacks.image.doc")
	local attach, find_visible = doc.attach, doc.find_visible
	doc.attach = function(buf)
		if _G.__cfg_image_doc_fts[vim.bo[buf].filetype] then return attach(buf) end
	end
	doc.find_visible = function(buf, cb)
		if vim.b[buf].cfg_images_off then return cb and cb({}) end
		return find_visible(buf, cb)
	end

	local function upvalue(fn, name)
		for i = 1, 64 do
			local n, v = debug.getupvalue(fn, i)
			if not n then return end
			if n == name then return v end
		end
	end
	local convert = require("snacks.image.convert")
	local Convert = upvalue(convert.convert, "Convert")
	local commands = Convert and Convert._resolve and upvalue(Convert._resolve, "commands")
	if type(commands) ~= "table" then return end
	-- Windows: snacks spawns converters by bare name (uv.spawn), and libuv only
	-- finds .exe that way, so npm's .cmd shims (mmdc) fail with ENOENT. Their
	-- full path works. Once per session, before any conversion runs.
	if vim.fn.has("win32") == 1 then
		for _, c in pairs(commands) do
			local list = type(c) == "table" and c.cmd
			for _, cmd in ipairs(type(list) == "table" and (list.cmd and { list } or list) or {}) do
				local path = type(cmd.cmd) == "string" and vim.fn.exepath(cmd.cmd) or ""
				if path:lower():match("%.cmd$") or path:lower():match("%.bat$") then cmd.cmd = path end
			end
		end
	end
	-- svg: snacks would use ImageMagick's own SVG reader, which gets text,
	-- gradients and CSS wrong. rsvg-convert (via the script) when available.
	for ext, kind in pairs({ puml = "plantuml", dot = "dot", svg = "svg" }) do
		commands[ext] = {
			ft = "png",
			cmd = { { cmd = vim.v.progpath, args = { "--clean", "-l", script, kind, "{src}", "{file}" } } },
		}
	end
end

vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("config.diagrams.snacks", { clear = true }),
	callback = function(ev)
		patch_snacks() -- runs before snacks' own (scheduled) attach
		-- snacks attaches only to languages from Snacks.image.langs(), which
		-- matches runtime paths against "queries/(.-)/images.scm": on Windows
		-- they use backslashes, the list comes back empty and no buffer ever
		-- gets inline images. Attach the allowed filetypes here too (snacks
		-- skips a buffer it has already attached, so elsewhere this is a no-op).
		if not (package.loaded["snacks.image"] and _G.__cfg_image_doc_fts[vim.bo[ev.buf].filetype]) then return end
		vim.schedule(function()
			if vim.api.nvim_buf_is_valid(ev.buf) then require("snacks.image.doc").attach(ev.buf) end
		end)
	end,
})

--- <leader>ti: inline images off/on for this buffer.
function M.toggle_inline(buf)
	buf = buf or vim.api.nvim_get_current_buf()
	if not package.loaded["snacks.image"] or not M.graphics() then
		return vim.notify("Inline images are off: this terminal can't show images (or `images = false` in local.lua).", vim.log.levels.WARN)
	end
	local off = not vim.b[buf].cfg_images_off
	vim.b[buf].cfg_images_off = off
	if off then
		Snacks.image.placement.clean(buf)
	else
		pcall(vim.api.nvim_exec_autocmds, "BufWinEnter", { group = "snacks.image.inline." .. buf, buffer = buf })
	end
	vim.notify("Inline images " .. (off and "off" or "on") .. " for this buffer")
end

---------------------------------------------------------------------------
-- Finding the diagram under the cursor
---------------------------------------------------------------------------

---@class cfg.Diagram
---@field kind "plantuml"|"mermaid"|"dot"
---@field text string
---@field row integer 0-based first line (to find it again after edits)

---@return cfg.Diagram|nil
local function fenced_block(buf, row)
	local ok, parser = pcall(vim.treesitter.get_parser, buf, "markdown")
	if not ok or not parser then return end
	parser:parse({ row, row + 1 })
	local node = parser:named_node_for_range({ row, 0, row, 0 }, { ignore_injections = true })
	while node and node:type() ~= "fenced_code_block" do
		node = node:parent()
	end
	if not node then return end
	local lang, content
	for child in node:iter_children() do
		if child:type() == "info_string" then
			for c in child:iter_children() do
				if c:type() == "language" then lang = vim.treesitter.get_node_text(c, buf):lower() end
			end
		elseif child:type() == "code_fence_content" then
			content = vim.treesitter.get_node_text(child, buf)
		end
	end
	local kind = lang and R.kinds[lang]
	if lang == "xml" and content and content:match("^%s*<svg") then kind = "svg" end
	if kind and content then return { kind = kind, text = content, row = (node:range()) } end
end

---@return cfg.Diagram|nil
local function startuml_block(buf, row)
	local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	local s
	for i = row + 1, 1, -1 do
		if lines[i]:find("@startuml", 1, true) then
			s = i
			break
		end
		if i <= row and lines[i]:find("@enduml", 1, true) then return end -- cursor is after a block
	end
	if not s then return end
	local e
	for i = s, #lines do
		if lines[i]:find("@enduml", 1, true) then
			e = i
			break
		end
	end
	if not e or e < row + 1 then return end
	-- Strip the comment leader that precedes @startuml ("  /// ", " * ", "# ").
	local prefix = vim.trim(lines[s]:match("^(.-)@startuml"))
	local pat = prefix ~= "" and ("^%s*" .. vim.pesc(prefix) .. " ?") or nil
	local out = {}
	for i = s, e do
		out[#out + 1] = pat and (lines[i]:gsub(pat, "", 1)) or lines[i]
	end
	return { kind = "plantuml", text = table.concat(out, "\n"), row = s - 1 }
end

--- The <svg>…</svg> element around the cursor (HTML, JSX/TSX, Vue, and HTML
--- injected into Markdown).
---@return cfg.Diagram|nil
local function svg_element(buf, row)
	local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
	local col = vim.api.nvim_win_get_buf(0) == buf and vim.api.nvim_win_get_cursor(0)[2] or #line:match("^%s*")
	local ok, node = pcall(vim.treesitter.get_node, { bufnr = buf, pos = { row, col } })
	if not ok then return end
	local elements = { element = true, jsx_element = true }
	while node do
		if elements[node:type()] then
			local text = vim.treesitter.get_node_text(node, buf)
			if text:match("^<svg[%s>]") then return { kind = "svg", text = text, row = (node:range()) } end
		end
		node = node:parent()
	end
end

---@return cfg.Diagram|nil
function M.at(buf, row)
	local kind = R.kinds[vim.bo[buf].filetype]
	if kind then return { kind = kind, text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"), row = 0 } end
	if vim.bo[buf].filetype == "markdown" then
		local d = fenced_block(buf, row)
		if d then return d end
	end
	return startuml_block(buf, row) or svg_element(buf, row)
end

---------------------------------------------------------------------------
-- Preview split
---------------------------------------------------------------------------
local ns = vim.api.nvim_create_namespace("config.diagram")
_G.__cfg_diagram = _G.__cfg_diagram or {}
local S = _G.__cfg_diagram -- { win, src, mark, text_buf }

local function out_path(d, ext)
	vim.fn.mkdir(cache_dir, "p")
	local key = vim.fn.sha256(d.kind .. "\0" .. vim.o.background .. "\0" .. d.text):sub(1, 16)
	return vim.fs.joinpath(cache_dir, key .. "." .. ext)
end

--- Which way this machine can show `d`: "image" | "text" | "external", or nil + reason.
local magick_hint = false
local function mode_for(d)
	local img, img_missing = R.command(d.kind, "png")
	if img and M.graphics() then
		if have_magick() then return "image" end
		if not magick_hint then
			magick_hint = true
			vim.notify("Install ImageMagick to see diagrams as images in this terminal (brew/apt/winget install imagemagick). Using text for now.", vim.log.levels.WARN)
		end
	end
	local txt, txt_missing = R.command(d.kind, "txt")
	if txt then return "text" end
	if img then return "external" end
	return nil, img_missing or txt_missing
end

function M.close()
	if S.win and vim.api.nvim_win_is_valid(S.win) then pcall(vim.api.nvim_win_close, S.win, true) end
	S.win = nil
	pcall(vim.api.nvim_del_augroup_by_name, "config.diagram.live")
end

local function ensure_win()
	if S.win and vim.api.nvim_win_is_valid(S.win) then return S.win end
	local from = vim.api.nvim_get_current_win()
	vim.cmd("rightbelow vsplit")
	S.win = vim.api.nvim_get_current_win()
	vim.api.nvim_win_set_width(S.win, math.max(40, math.floor(vim.o.columns * 0.45)))
	vim.wo[S.win].winfixwidth = true
	vim.api.nvim_set_current_win(from)
	return S.win
end

local function winbar(d, mode)
	local name = ({ plantuml = "PlantUML", mermaid = "Mermaid", dot = "Graphviz", svg = "SVG" })[d.kind]
	return (" %s · %s   <leader>cV opens it in the viewer, q closes"):format(name, mode)
end

local function show_text(d, text)
	local win = ensure_win()
	if not (S.text_buf and vim.api.nvim_buf_is_valid(S.text_buf)) then
		S.text_buf = vim.api.nvim_create_buf(false, true)
		vim.bo[S.text_buf].bufhidden = "hide"
		vim.keymap.set("n", "q", M.close, { buffer = S.text_buf, desc = "Close diagram preview" })
	end
	local buf = S.text_buf
	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text, "\n", { plain = true }))
	vim.bo[buf].modifiable = false
	if vim.api.nvim_win_get_buf(win) ~= buf then vim.api.nvim_win_set_buf(win, buf) end
	vim.wo[win].wrap = false
	vim.wo[win].number = false
	vim.wo[win].relativenumber = false
	vim.wo[win].winbar = winbar(d, "text")
end

local function show_image(d, png)
	local win = ensure_win()
	local old = vim.api.nvim_win_get_buf(win)
	vim.api.nvim_win_call(win, function() vim.cmd.edit(vim.fn.fnameescape(png)) end)
	local buf = vim.api.nvim_win_get_buf(win)
	vim.bo[buf].bufhidden = "wipe"
	vim.keymap.set("n", "q", M.close, { buffer = buf, desc = "Close diagram preview" })
	vim.wo[win].winbar = winbar(d, "image")
	if old ~= buf and old ~= S.text_buf and vim.api.nvim_buf_is_valid(old) and vim.bo[old].filetype == "image" then
		pcall(vim.api.nvim_buf_delete, old, { force = true })
	end
end

--- Render `d` to an svg/png and open it in the OS viewer.
function M.open_external(d)
	d = d or M.at(0, vim.api.nvim_win_get_cursor(0)[1] - 1)
	if not d then return vim.notify("No diagram under the cursor.", vim.log.levels.WARN) end
	local out = out_path(d, "svg")
	local function open()
		if not M.remote_headless() then return vim.ui.open(out) end
		-- Over SSH the viewer would start on this machine, which has no display.
		-- Hand over a command to fetch the file instead (the clipboard reaches
		-- the local terminal through OSC 52: Windows Terminal, Ghostty, ...).
		local host = (vim.env.SSH_CONNECTION or ""):match("^%S+%s+%S+%s+(%S+)") or vim.uv.os_gethostname()
		local cmd = ("scp %s@%s:%s ."):format(vim.env.USER or vim.uv.os_get_passwd().username, host, out)
		pcall(vim.fn.setreg, "+", cmd)
		vim.notify(("Rendered to %s\nThis is an SSH session without a display, so no viewer can open here.\n"
			.. "Copied to the clipboard, to run on your own machine:\n  %s"):format(out, cmd))
	end
	if vim.uv.fs_stat(out) then return open() end
	R.render({ kind = d.kind, fmt = "svg", text = d.text, out = out, dark = vim.o.background == "dark" }, function(ok, res)
		if not ok then return vim.notify("Diagram: " .. res, vim.log.levels.ERROR) end
		open()
	end)
end

--- Logged in over SSH with no display to open windows on.
function M.remote_headless()
	if not (vim.env.SSH_CONNECTION or vim.env.SSH_TTY) then return false end
	if vim.fn.has("win32") == 1 or vim.fn.has("mac") == 1 then return false end -- viewers open on the remote's own desktop
	return not (vim.env.DISPLAY or vim.env.WAYLAND_DISPLAY)
end

local function render_into_preview(d, force_mode)
	local mode, missing = force_mode or mode_for(d)
	if not mode then return vim.notify("Can't show this " .. d.kind .. " diagram: needs " .. missing, vim.log.levels.WARN) end
	if mode == "external" then
		if not M.remote_headless() then
			vim.notify("This terminal can't show images, and " .. d.kind .. " has no text renderer here: opening the system viewer.")
		end
		return M.open_external(d)
	end
	if mode == "text" then
		local width = math.max(40, math.floor(vim.o.columns * 0.45)) - 2
		return R.render({ kind = d.kind, fmt = "txt", text = d.text, width = width }, function(ok, res)
			if ok and vim.trim(res) ~= "" then return show_text(d, res) end
			-- PlantUML only draws some diagram types as text.
			if R.command(d.kind, "png") then
				if not M.remote_headless() then vim.notify("No text version of this diagram: opening the system viewer.") end
				return M.open_external(d)
			end
			show_text(d, "Diagram error:\n\n" .. res)
		end)
	end
	local png = out_path(d, "png")
	if vim.uv.fs_stat(png) then return show_image(d, png) end
	R.render({ kind = d.kind, fmt = "png", text = d.text, out = png, dark = vim.o.background == "dark" }, function(ok, res)
		if ok then return show_image(d, png) end
		show_text(d, "Diagram error:\n\n" .. res)
	end)
end

--- Preview the diagram under the cursor; again on the same one closes it.
function M.preview(force_mode)
	local buf = vim.api.nvim_get_current_buf()
	local d = M.at(buf, vim.api.nvim_win_get_cursor(0)[1] - 1)
	if not d then
		if S.win and vim.api.nvim_win_is_valid(S.win) then return M.close() end
		return vim.notify("No diagram under the cursor (fenced ```mermaid/plantuml/dot/svg block, @startuml…@enduml, <svg> element, or a diagram/.svg file).", vim.log.levels.WARN)
	end
	local same = S.src == buf and S.mark and (vim.api.nvim_buf_get_extmark_by_id(buf, ns, S.mark, {})[1] == d.row)
	if same and S.win and vim.api.nvim_win_is_valid(S.win) and not force_mode then return M.close() end

	S.src = buf
	vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	S.mark = vim.api.nvim_buf_set_extmark(buf, ns, d.row, 0, {})
	render_into_preview(d, force_mode)

	-- Redraw on save. The extmark follows the block when lines above change.
	local group = vim.api.nvim_create_augroup("config.diagram.live", { clear = true })
	vim.api.nvim_create_autocmd("BufWritePost", {
		group = group,
		buffer = buf,
		callback = function()
			if not (S.win and vim.api.nvim_win_is_valid(S.win)) then return true end
			local row = vim.api.nvim_buf_get_extmark_by_id(buf, ns, S.mark, {})[1]
			local nd = row and M.at(buf, row)
			if nd then render_into_preview(nd, force_mode) end
		end,
	})
	vim.api.nvim_create_autocmd("WinClosed", {
		group = group,
		callback = function(ev)
			if tonumber(ev.match) == S.win then
				S.win = nil
				pcall(vim.api.nvim_del_augroup_by_name, "config.diagram.live")
			end
		end,
	})
end

util.map("n", "<leader>cv", function() M.preview() end, "Preview diagram")
util.map("n", "<leader>cV", function() M.open_external() end, "Open diagram in system viewer")
util.map("n", "<leader>ti", function() M.toggle_inline() end, "Toggle inline images")
vim.api.nvim_create_user_command("Diagram", function(o)
	local a = o.args
	if a == "open" then return M.open_external() end
	M.preview(a == "text" and "text" or nil)
end, { nargs = "?", complete = function() return { "preview", "open", "text" } end, desc = "Preview the diagram under the cursor" })

return M
