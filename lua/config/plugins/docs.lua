-- Documentation comments (neogen), loaded on first use. Reads the signature
-- with tree-sitter and inserts a template. Placeholders are snippet tabstops:
-- <Tab>/<S-Tab> jump between them (via blink + vim.snippet).
--
--   <leader>cd  document the function/class/type under the cursor
--   <leader>cF  file-level header comment
--
-- Conventions: C/C++ Doxygen, Rust rustdoc, Python Google docstrings,
-- shell Google style, Lua EmmyLua/LuaCATS, JS JSDoc, TS TSDoc, Go godoc.
if not require("config.pack").has("neogen") then return end

local map = require("config.util").map

local ready = false -- module-local: re-setup after :ConfigReload
local function neogen()
	local n = require("neogen")
	if not ready then
		ready = true
		n.setup({
			snippet_engine = "nvim",
			languages = {
				c = { template = { annotation_convention = "doxygen" } },
				cpp = { template = { annotation_convention = "doxygen" } },
				rust = { template = { annotation_convention = "rustdoc" } },
				python = { template = { annotation_convention = "google_docstrings" } },
				sh = { template = { annotation_convention = "google_bash" } },
				lua = { template = { annotation_convention = "emmylua" } },
				javascript = { template = { annotation_convention = "jsdoc" } },
				typescript = { template = { annotation_convention = "tsdoc" } },
				typescriptreact = { template = { annotation_convention = "tsdoc" } },
				go = { template = { annotation_convention = "godoc" } },
			},
		})
	end
	return n
end

map("n", "<leader>cd", function() neogen().generate() end, "Generate doc comment")
map("n", "<leader>cF", function() neogen().generate({ type = "file" }) end, "Generate file doc comment")
