-- Called by snacks.image (config/diagrams.lua) to draw PlantUML / Graphviz / SVG
-- blocks inline:  nvim -l scripts/render-diagram.lua <kind> <src> <out.png>
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(vim.fn.fnamemodify(script, ":p"))))
package.path = ("%s/lua/?.lua;%s/lua/?/init.lua;"):format(root, root) .. package.path

local kind, src, out = arg[1], arg[2], arg[3]
if not (kind and src and out) then
	io.stderr:write("usage: nvim -l scripts/render-diagram.lua <plantuml|dot|svg> <src> <out.png>\n")
	os.exit(2)
end
local f = assert(io.open(src, "rb"))
local text = f:read("*a")
f:close()

local ok, res = require("config.diagram_render").render({ kind = kind, fmt = "png", text = text, out = out })
if not ok then
	io.stderr:write(res, "\n")
	os.exit(1)
end
