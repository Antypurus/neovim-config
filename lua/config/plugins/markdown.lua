-- Markdown rendered inside Neovim (render-markdown.nvim): headings, tables,
-- code blocks, lists, checkboxes, quotes/callouts, links. Plain text, no
-- browser, so it works the same offline.
--   * Rendered in normal mode. Raw text while you're in insert mode, and on
--     the cursor line, so editing stays exact.
--   * Loaded the first time a Markdown file opens: no startup cost.
--
--   <leader>tm  toggle rendering for this buffer
--   <leader>tM  side-by-side: raw on the left, rendered preview on the right
local pack = require("config.pack")
if not pack.installed("render-markdown.nvim") then return end

local opts = {
	file_types = { "markdown" },
	render_modes = { "n", "c", "t" }, -- raw in insert/visual mode
	anti_conceal = { enabled = true }, -- raw on the cursor line
	heading = { sign = false, icons = vim.g.have_nerd_font and nil or { "# ", "## ", "### ", "#### ", "##### ", "###### " } },
	code = { sign = false, style = "full", border = "thin", width = "block", left_pad = 1, right_pad = 1 },
	pipe_table = { preset = "round" },
	-- Skip huge files (big logs/changelogs): rendering cost grows with size.
	max_file_size = 2.0, -- MB
}

local function keymaps(buf)
	local m = function(lhs, fn, desc) vim.keymap.set("n", lhs, fn, { buffer = buf, desc = desc }) end
	m("<leader>tm", function() require("render-markdown").buf_toggle() end, "Toggle Markdown rendering")
	m("<leader>tM", function() require("render-markdown").preview() end, "Markdown preview (side-by-side)")
end

if pack.has("render-markdown.nvim") then
	-- :ConfigReload: already loaded, so apply changed options.
	require("render-markdown").setup(opts)
end

vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("config.markdown", { clear = true }),
	pattern = "markdown",
	callback = function(ev)
		if not pack.has("render-markdown.nvim") then
			vim.g.render_markdown_config = opts -- read by the plugin when it loads
			pack.load("render-markdown.nvim") -- attaches to this buffer itself
		end
		keymaps(ev.buf)
	end,
})
