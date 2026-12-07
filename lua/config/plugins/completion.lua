-- blink.cmp, loaded on first InsertEnter/CmdlineEnter. The fuzzy matcher is a
-- native Rust library. Online it is downloaded automatically. Offline,
-- scripts/offline.lua places the prebuilt binary. If the binary is missing,
-- blink falls back to the Lua matcher without an error.
if not require("config.pack").has("blink.cmp") then return end

local machine = require("config.machine")

local opts = {
	keymap = {
		preset = "default", -- <C-y> accept, <C-space> menu/docs, <C-n>/<C-p>, <C-e> hide, <C-k> signature
		["<Tab>"] = {
			function(cmp)
				if cmp.is_visible() then return cmp.accept() end
			end,
			"snippet_forward",
			"fallback",
		},
		["<S-Tab>"] = {
			function(cmp)
				if cmp.is_visible() then return cmp.select_prev() end
			end,
			"snippet_backward",
			"fallback",
		},
	},
	appearance = { nerd_font_variant = "mono" },
	completion = {
		documentation = { auto_show = true, auto_show_delay_ms = 300 },
		-- Plain list without ghost text: less redraw while typing.
		ghost_text = { enabled = false },
	},
	sources = { default = { "lsp", "path", "snippets", "buffer" } },
	snippets = { preset = "default" }, -- builtin vim.snippet. No LuaSnip needed
	signature = { enabled = true },
	fuzzy = {
		implementation = "prefer_rust",
		prebuilt_binaries = { download = not machine.offline },
	},
	cmdline = { enabled = true },
}

if package.loaded["blink.cmp"] then
	-- :ConfigReload. blink's setup() runs only once, so merge the new options
	-- into its live config. Changes to keymaps need <leader>rR.
	require("blink.cmp.config").merge_with(opts)
	return
end

require("config.util").lazy("blink", { "InsertEnter", "CmdlineEnter" }, function()
	require("blink.cmp").setup(opts)
end)
