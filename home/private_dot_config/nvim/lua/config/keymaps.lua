-- Vertical scroll and center
vim.keymap.set("n", "<C-d>", "<C-d>zz")
vim.keymap.set("n", "<C-u>", "<C-u>zz")

-- Keep n moving forward even after a backward search with `?`.
vim.keymap.set("n", "n", "'Nn'[v:searchforward].'zzzv'", { expr = true, desc = "Next Search Result" })
vim.keymap.set("n", "N", "'nN'[v:searchforward].'zzzv'", { expr = true, desc = "Prev Search Result" })

-- To paste over a selection without changing the register, use `P` in Visual mode.
vim.keymap.set({ "n", "v" }, "<leader>d", [["_d]], { desc = "Delete to black hole register" })

-- Yank relative path to system clipboard
vim.keymap.set("n", "<leader>yp", function()
  vim.fn.setreg("+", vim.fn.expand("%:."))
end, { desc = "Yank relative path" })

-- Yank absolute path
vim.keymap.set("n", "<leader>yP", function()
  vim.fn.setreg("+", vim.fn.expand("%:p"))
end, { desc = "Yank absolute path" })

local function root()
  local path = vim.api.nvim_buf_get_name(0)
  local deepest = ""
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
    local dir = client.root_dir
    if dir and vim.startswith(path, dir .. "/") and #dir > #deepest then
      deepest = dir
    end
  end
  return deepest ~= "" and deepest or vim.fs.root(0, ".git") or vim.uv.cwd()
end

local function map(lhs, rhs, desc, mode)
  vim.keymap.set(mode or "n", lhs, rhs, { desc = desc })
end

local function pick(source, project)
  return function()
    Snacks.picker.pick(source, project and { cwd = root() } or {})
  end
end

map("<leader><space>", pick("files", true), "Find files (project)")
map("<leader>ff", pick("files", true), "Find files (project)")
map("<leader>fF", pick("files"), "Find files (cwd)")
map("<leader>fr", pick("recent"), "Recent files")
map("<leader>,", pick("buffers"), "Switch buffers")
map("<leader>:", pick("command_history"), "Command history")
map("<leader>/", pick("grep", true), "Grep (project)")
map("<leader>sg", pick("grep", true), "Grep (project)")
map("<leader>sG", pick("grep"), "Grep (cwd)")
map("<leader>sw", pick("grep_word", true), "Grep word or selection", { "n", "x" })
map("<leader>st", pick("todo_comments"), "Find TODO comments")
map("<leader>sr", function()
  require("grug-far").open()
end, "Search and replace")
map("<leader>gd", pick("git_diff"), "Git diff (hunks)")
map("<leader>gl", function()
  Snacks.picker.git_log({ cwd = vim.fs.root(0, ".git"), confirm = "close" })
end, "Git log")
map("<leader>gf", function()
  Snacks.picker.git_log_file({ cwd = vim.fs.root(0, ".git"), confirm = "close" })
end, "Git file history")

local function toggle_files(path)
  if not MiniFiles.close() then
    MiniFiles.open(path, true)
  end
end
local function explore_project()
  toggle_files(root())
end
local function explore_cwd()
  toggle_files(vim.uv.cwd())
end
map("<leader>e", explore_project, "Toggle mini.files (project)")
map("<leader>fe", explore_project, "Toggle mini.files (project)")
map("<leader>E", explore_cwd, "Toggle mini.files (cwd)")
map("<leader>fE", explore_cwd, "Toggle mini.files (cwd)")
map("<leader>fm", function()
  toggle_files(vim.api.nvim_buf_get_name(0))
end, "Toggle mini.files (current file)")
map("<leader>fM", explore_cwd, "Toggle mini.files (cwd)")

map("[b", "<cmd>bprevious<cr>", "Previous buffer")
map("]b", "<cmd>bnext<cr>", "Next buffer")
map("<C-h>", "<cmd>BufferLineCyclePrev<cr>", "Previous buffer")
local multicursor = vim.api.nvim_create_namespace("nvim.multicursor")
map("<C-l>", function()
  local cursors = vim.api.nvim_buf_get_extmarks(0, multicursor, 0, -1, { limit = 1 })
  if #cursors > 0 then
    vim.api.nvim_buf_clear_namespace(0, multicursor, 0, -1)
    vim.cmd("nohlsearch | diffupdate | redraw!")
  else
    vim.cmd.BufferLineCycleNext()
  end
end, "Clear multicursors or next buffer")
map("<leader>bd", function()
  local buf = vim.api.nvim_get_current_buf()
  local last = vim.bo[buf].buflisted and #vim.fn.getbufinfo({ buflisted = 1 }) == 1
  Snacks.bufdelete()
  local replacement = vim.api.nvim_get_current_buf()
  if
    last
    and replacement ~= buf
    and vim.api.nvim_buf_get_name(replacement) == ""
    and not vim.bo[replacement].modified
  then
    local reuse = #vim.fn.win_findbuf(replacement) == 1
    Snacks.dashboard.open({ win = 0, buf = reuse and replacement or nil })
  end
end, "Close buffer")
map("<leader>bo", function()
  Snacks.bufdelete.other()
end, "Close other buffers")
map("<leader>gg", function()
  Snacks.lazygit({ cwd = vim.fs.root(0, ".git") })
end, "Lazygit")
map("<leader>ft", function()
  Snacks.terminal(nil, { cwd = root() })
end, "Terminal (project)")
map("<leader>fT", function()
  Snacks.terminal()
end, "Terminal (cwd)")
local function terminal()
  Snacks.terminal.focus(nil, { cwd = root() })
end
map({ "<C-/>", "<C-_>" }, terminal, "Focus project terminal")

map("<Esc>", "<cmd>nohlsearch<cr><Esc>", "Clear search highlight")
map("<leader>ur", "<cmd>nohlsearch<bar>diffupdate<bar>redraw!<cr>", "Redraw and clear search highlight")
map("<C-s>", "<cmd>write<cr><Esc>", "Save file", { "i", "x", "n" })
map("<leader>cd", function()
  local has_file_error = vim.iter(vim.diagnostic.get(0)):any(function(diagnostic)
    return vim.tbl_get(diagnostic, "user_data", "file_error") == true
  end)
  vim.diagnostic.open_float({ scope = has_file_error and "buffer" or "line" })
end, "Show diagnostics")
map("<leader>xx", vim.diagnostic.setqflist, "All diagnostics (quickfix)")
map("<leader>xX", function()
  local title = "Buffer diagnostics"
  local current = vim.fn.getloclist(0, { title = 0, id = 0 })
  local has_diagnostics = #vim.diagnostic.get(0) > 0
  if not has_diagnostics and current.title ~= title then
    vim.notify("No buffer diagnostics")
    return
  end
  if current.id ~= 0 and current.title ~= title then
    vim.fn.setloclist(0, {}, " ", { nr = "$", title = title })
  end
  vim.diagnostic.setloclist({ title = title, open = has_diagnostics })
end, "Buffer diagnostics (location list)")
map("<leader>qs", function()
  require("persistence").load()
end, "Restore session")
Snacks.toggle.option("wrap", { name = "Word wrap" }):map("<leader>uw")

map("<leader>-", "<C-w>s", "Split below")
map("<leader>|", "<C-w>v", "Split right")
map("<leader>wd", "<C-w>c", "Close window")
map("<leader>wo", "<C-w>o", "Close other windows")
map("<leader>w=", "<C-w>=", "Equalize windows")
for dir in ("jk"):gmatch(".") do
  map("<C-" .. dir .. ">", "<C-w>" .. dir, "Focus window " .. dir)
end
map("<A-j>", "<cmd>move .+1<cr>==", "Move line down")
map("<A-k>", "<cmd>move .-2<cr>==", "Move line up")
map("<A-j>", ":move '>+1<cr>gv=gv", "Move selection down", "x")
map("<A-k>", ":move '<-2<cr>gv=gv", "Move selection up", "x")
