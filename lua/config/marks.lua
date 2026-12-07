-- Harpoon-style file marks: a short, ordered list of files per project, each
-- jumped to by its number. No plugin needed, so nothing to download offline.
--
--   <leader>a      add/remove current file
--   <C-e>          menu: edit the list like a buffer. dd removes, move lines
--                  to reorder, <CR> opens. Saved on close (q / <Esc>).
--   <leader>1..9   jump to mark N (restores the cursor position)
--   ]m / [m        next / previous mark
--
-- Project = git root of the current file (else cwd). Lists are stored in
-- stdpath("data")/marks/*.json, outside the repo.
local map = require("config.util").map

local M = {}

local store_dir = vim.fs.joinpath(vim.fn.stdpath("data"), "marks")

local function project_root()
	local buf_root = vim.fs.root(0, ".git")
	return vim.fs.normalize(buf_root or vim.fn.getcwd())
end

local function store_file(root)
	-- One file per project. Turn the path into a safe file name on every OS.
	return vim.fs.joinpath(store_dir, (root:gsub("[\\/:]", "%%")) .. ".json")
end

---@return { path: string, row: integer, col: integer }[]
local function load(root)
	local f = io.open(store_file(root), "r")
	if not f then return {} end
	local ok, data = pcall(vim.json.decode, f:read("*a"))
	f:close()
	return ok and type(data) == "table" and data or {}
end

local function save(root, list)
	vim.fn.mkdir(store_dir, "p")
	local f = assert(io.open(store_file(root), "w"))
	f:write(vim.json.encode(list))
	f:close()
end

local function rel(root, abs)
	abs = vim.fs.normalize(abs)
	local prefix = root:sub(-1) == "/" and root or root .. "/"
	return abs:sub(1, #prefix) == prefix and abs:sub(#prefix + 1) or abs
end

local function abs(root, path)
	if path:match("^/") or path:match("^%a:[/\\]") then return path end
	return vim.fs.joinpath(root, path)
end

local function index_of(list, path)
	for i, m in ipairs(list) do
		if m.path == path then return i end
	end
end

function M.toggle()
	local name = vim.api.nvim_buf_get_name(0)
	if name == "" or vim.bo.buftype ~= "" then return end
	local root = project_root()
	local list, path = load(root), rel(root, name)
	local i = index_of(list, path)
	if i then
		table.remove(list, i)
		vim.notify(("Unmarked %s"):format(path))
	else
		local pos = vim.api.nvim_win_get_cursor(0)
		list[#list + 1] = { path = path, row = pos[1], col = pos[2] }
		vim.notify(("Marked %d: %s"):format(#list, path))
	end
	save(root, list)
end

function M.select(n)
	local root = project_root()
	local m = load(root)[n]
	if not m then return vim.notify(("No mark %d"):format(n), vim.log.levels.WARN) end
	vim.cmd.edit(vim.fn.fnameescape(abs(root, m.path)))
	pcall(vim.api.nvim_win_set_cursor, 0, { m.row or 1, m.col or 0 })
end

function M.cycle(step)
	local root = project_root()
	local list = load(root)
	if #list == 0 then return end
	local cur = index_of(list, rel(root, vim.api.nvim_buf_get_name(0))) or (step > 0 and 0 or 1)
	M.select((cur - 1 + step) % #list + 1)
end

function M.menu()
	local root = project_root()
	local list = load(root)
	local by_path = {}
	for _, m in ipairs(list) do
		by_path[m.path] = m
	end

	local buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.tbl_map(function(m) return m.path end, list))
	vim.bo[buf].bufhidden = "wipe"
	local width = math.min(math.max(60, math.floor(vim.o.columns * 0.5)), vim.o.columns - 4)
	local height = math.min(math.max(#list, 5), 15)
	local win = vim.api.nvim_open_win(buf, true, {
		relative = "editor",
		width = width,
		height = height,
		row = math.floor((vim.o.lines - height) / 2) - 1,
		col = math.floor((vim.o.columns - width) / 2),
		style = "minimal",
		border = "rounded",
		title = " Marks: " .. vim.fs.basename(root) .. " ",
		title_pos = "center",
		footer = " <CR> open · dd remove · reorder lines · q close ",
		footer_pos = "center",
	})
	vim.wo[win].number = true
	vim.wo[win].cursorline = true

	-- Write the edited list back. Keeps saved cursor positions for files that remain.
	local function commit()
		if not vim.api.nvim_buf_is_valid(buf) then return end
		local new = {}
		for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
			line = vim.trim(line)
			if line ~= "" and not index_of(new, line) then new[#new + 1] = by_path[line] or { path = line, row = 1, col = 0 } end
		end
		save(root, new)
	end

	local function close()
		commit()
		if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
	end

	local o = { buffer = buf, nowait = true }
	vim.keymap.set("n", "q", close, o)
	vim.keymap.set("n", "<Esc>", close, o)
	vim.keymap.set("n", "<C-e>", close, o)
	vim.keymap.set("n", "<CR>", function()
		local n = vim.api.nvim_win_get_cursor(win)[1]
		close()
		M.select(n)
	end, o)
	vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = close })
end

-- Remember where the cursor was in a marked file, so jumping back lands there.
vim.api.nvim_create_autocmd("BufLeave", {
	group = vim.api.nvim_create_augroup("config.marks", { clear = true }),
	callback = function(ev)
		if vim.bo[ev.buf].buftype ~= "" or ev.file == "" then return end
		local root = project_root()
		local list = load(root)
		local i = index_of(list, rel(root, vim.api.nvim_buf_get_name(ev.buf)))
		if not i then return end
		local pos = vim.api.nvim_win_get_cursor(0)
		if list[i].row ~= pos[1] or list[i].col ~= pos[2] then
			list[i].row, list[i].col = pos[1], pos[2]
			save(root, list)
		end
	end,
})

map("n", "<leader>a", M.toggle, "Mark/unmark file")
map("n", "<C-e>", M.menu, "Marks menu")
for i = 1, 9 do
	map("n", "<leader>" .. i, function() M.select(i) end, "Go to mark " .. i)
end
map("n", "]m", function() M.cycle(1) end, "Next mark")
map("n", "[m", function() M.cycle(-1) end, "Previous mark")

return M
