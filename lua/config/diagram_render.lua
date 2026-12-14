-- Diagram / SVG source -> png / svg / text. No plugin dependencies, so it also runs
-- under `nvim -l scripts/render-diagram.lua`, which snacks.image calls to draw
-- PlantUML and Graphviz blocks inline (config/diagrams.lua).
--
--   kind     tools, first found wins
--   plantuml plantuml (native build from `nvim -l scripts/offline.lua tools`,
--            or brew/apt), else plantuml.jar + java ($PLANTUML_JAR, or
--            stdpath("data")/bin/plantuml.jar). Text: -tutxt (sequence diagrams
--            and a few others; the rest fail and fall back to an image).
--   mermaid  images: mmdc (npm i -g @mermaid-js/mermaid-cli).
--            text: mermaid-ascii (flowcharts and sequence diagrams).
--   dot      Graphviz `dot`. Images only.
--   svg      rsvg-convert (librsvg: accurate), else ImageMagick. Drawn on white,
--            since most SVGs assume a light page. Images only.
local M = {}

local is_win = vim.fn.has("win32") == 1

M.kinds = {
	plantuml = "plantuml", puml = "plantuml", uml = "plantuml", pu = "plantuml",
	mermaid = "mermaid", mmd = "mermaid",
	dot = "dot", graphviz = "dot", gv = "dot",
	svg = "svg",
}

local function exe(name)
	local p = vim.fn.exepath(name)
	if p ~= "" then return p end
	-- stdpath("data")/bin is on PATH inside the editor (config/options.lua),
	-- but not necessarily in a `nvim -l` child started from elsewhere.
	local file = name .. (is_win and ".exe" or "")
	for _, dir in ipairs({ "bin", "tools/" .. name }) do
		local p = vim.fs.joinpath(vim.fn.stdpath("data"), dir, file)
		if vim.uv.fs_stat(p) then return p end
	end
end

local function plantuml()
	local p = exe("plantuml")
	if p then return { p } end
	local jar = vim.env.PLANTUML_JAR or vim.fs.joinpath(vim.fn.stdpath("data"), "bin", "plantuml.jar")
	local java = exe("java")
	if java and vim.uv.fs_stat(jar) then return { java, "-Djava.awt.headless=true", "-jar", jar } end
end

--- The command for kind+format, or nil and what to install.
---@param kind "plantuml"|"mermaid"|"dot"
---@param fmt "png"|"svg"|"txt"
---@return string[]|nil cmd, string? missing
function M.command(kind, fmt)
	if kind == "plantuml" then
		local base = plantuml()
		if not base then return nil, "plantuml (`nvim -l scripts/offline.lua tools`, or brew/apt install plantuml)" end
		local t = ({ png = "-tpng", svg = "-tsvg", txt = "-tutxt" })[fmt]
		return vim.list_extend(vim.deepcopy(base), { t, "-charset", "UTF-8", "-pipe" })
	elseif kind == "mermaid" then
		if fmt == "txt" then
			local p = exe("mermaid-ascii")
			if not p then return nil, "mermaid-ascii (`nvim -l scripts/offline.lua tools`)" end
			return { p }
		end
		local p = exe("mmdc")
		if not p then return nil, "mmdc (npm install -g @mermaid-js/mermaid-cli)" end
		return { p }
	elseif kind == "dot" then
		if fmt == "txt" then return nil, "a text renderer (Graphviz only makes images)" end
		local p = exe("dot")
		if not p then return nil, "Graphviz `dot` (brew/apt/winget install graphviz)" end
		return { p, "-T" .. fmt }
	elseif kind == "svg" then
		if fmt == "svg" then return { "copy" } end -- already is one
		if fmt == "txt" then return nil, "a text renderer (SVG is shown as an image, or in the viewer)" end
		local rsvg = exe("rsvg-convert")
		if rsvg then return { rsvg, "--zoom", "2", "--background-color", "white" } end
		local magick = exe("magick")
		if magick then return { magick, "-density", "192", "-background", "white", "svg:-", "-flatten", "png:-" } end
		return nil, "rsvg-convert (brew install librsvg / apt install librsvg2-bin) or ImageMagick"
	end
	return nil, "a renderer for " .. tostring(kind)
end

--- Render `text`. png/svg are written to `out`; txt is returned.
--- Async when `cb` is given, else blocking.
---@param opts { kind: string, fmt: "png"|"svg"|"txt", text: string, out?: string, width?: integer, dark?: boolean }
---@param cb? fun(ok: boolean, result: string) result = text, the out path, or an error message
function M.render(opts, cb)
	local cmd, missing = M.command(opts.kind, opts.fmt)
	local done = function(ok, res)
		if cb then
			cb(ok, res)
		end
		return ok, res
	end
	if not cmd then return done(false, "needs " .. missing) end
	if opts.kind == "svg" then
		-- Inline <svg> in HTML usually omits the namespace; renderers require it.
		if not opts.text:find("xmlns", 1, true) then
			opts = vim.tbl_extend("force", opts, { text = opts.text:gsub("<svg", '<svg xmlns="http://www.w3.org/2000/svg"', 1) })
		end
		if opts.fmt == "svg" then
			local f = io.open(opts.out, "wb")
			if not f then return done(false, "cannot write " .. opts.out) end
			f:write(opts.text)
			f:close()
			return done(true, opts.out)
		end
	end

	local stdin, tmp_in = opts.text, nil
	if opts.kind == "mermaid" and opts.fmt ~= "txt" then
		-- mmdc reads files: input and output path by name.
		tmp_in = vim.fn.tempname() .. ".mmd"
		vim.fn.writefile(vim.split(opts.text, "\n", { plain = true }), tmp_in)
		vim.list_extend(cmd, { "-i", tmp_in, "-o", opts.out, "-b", "transparent", "-t", opts.dark and "dark" or "default" })
		stdin = nil
	elseif opts.kind == "mermaid" and opts.width then
		vim.list_extend(cmd, { "--max-width", tostring(opts.width) })
	end
	if opts.kind == "plantuml" and not opts.text:find("@start%a+") then
		stdin = "@startuml\n" .. opts.text .. "\n@enduml\n" -- markdown blocks often leave these out
	end

	local function finish(r)
		if tmp_in then os.remove(tmp_in) end
		local err = vim.trim((r.stderr or "") ~= "" and r.stderr or (r.stdout or ""))
		if r.code ~= 0 then return false, err ~= "" and err or ("exit code " .. r.code) end
		if opts.fmt == "txt" then return true, r.stdout or "" end
		if opts.kind ~= "mermaid" then
			-- plantuml -pipe / dot write the image to stdout.
			local f = io.open(opts.out, "wb")
			if not f then return false, "cannot write " .. opts.out end
			f:write(r.stdout or "")
			f:close()
		end
		if not vim.uv.fs_stat(opts.out) then return false, "no output from " .. vim.fs.basename(cmd[1]) end
		return true, opts.out
	end

	-- Binary stdout for images: text = false.
	local sys_opts = { stdin = stdin, text = opts.fmt == "txt" }
	if cb then
		vim.system(cmd, sys_opts, function(r)
			local ok, res = finish(r)
			vim.schedule(function() cb(ok, res) end)
		end)
		return
	end
	local ok, r = pcall(function() return vim.system(cmd, sys_opts):wait(60000) end)
	if not ok then return done(false, tostring(r)) end
	return done(finish(r))
end

return M
