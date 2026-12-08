-- Run with the dotfiles configuration loaded in an isolated Neovim profile.
local root = vim.fn.tempname()
local function write(path, text)
  path = root .. "/" .. path
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  assert(vim.fn.writefile(vim.split(text, "\n", { plain = true }), path) == 0)
  return path
end

local function change_file(dir, basename, replacement)
  MiniFiles.open(root .. "/" .. dir, false)
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
  for row, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if vim.endswith(line, basename) then
      local lines = replacement and { line:sub(1, #line - #basename) .. replacement } or {}
      vim.api.nvim_buf_set_lines(buf, row - 1, row, false, lines)
      vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
      assert(MiniFiles.synchronize())
      MiniFiles.close()
      return
    end
  end
  error("Could not find " .. basename)
end

local function run()
  vim.fn.confirm = function()
    return 1
  end
  local from = write("rename/foo", "rename me")
  local victim = write("rename/foo-other", "do not rename")
  local destination = write("rename/bar%-other", "do not overwrite")
  vim.cmd.edit(victim)
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "unsaved text" })
  change_file("rename", "foo", "bar%")
  assert(vim.uv.fs_stat(root .. "/rename/bar%") and not vim.uv.fs_stat(from))
  assert(vim.uv.fs_realpath(vim.api.nvim_buf_get_name(buf)) == vim.uv.fs_realpath(victim))
  assert(vim.bo[buf].modified and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "unsaved text")
  assert(vim.fn.readfile(destination)[1] == "do not overwrite")
  assert(vim.fn.readfile(victim)[1] == "do not rename")
  vim.cmd.bdelete({ bang = true })

  local first = write("first/same", "first")
  local second = write("second/same", "second")
  change_file("first", "same", nil)
  change_file("second", "same", nil)
  assert(not vim.uv.fs_stat(first) and not vim.uv.fs_stat(second))
  local contents = {}
  for _, path in ipairs(vim.fn.glob(vim.fn.stdpath("data") .. "/mini.files/trash/*/same", false, true)) do
    contents[vim.fn.readfile(path)[1]] = true
  end
  assert(contents.first and contents.second, "Trash must keep both copies")

  for _, json in ipairs({ "true", "123", "null", "[]", "{" }) do
    write("project/package.json", json)
    local file = write("project/file.ts", "const value = 1")
    vim.cmd.edit(file)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "const value = 2" })
    vim.cmd.write({ mods = { silent = true } })
    assert(vim.fn.readfile(file)[1] == "const value = 2")
  end

  local location = vim.api.nvim_get_current_win()
  local item = { bufnr = vim.api.nvim_get_current_buf(), lnum = 1, text = "keep" }
  vim.fn.setloclist(location, {}, " ", { title = "Build results", items = { item } })
  local old = vim.fn.getloclist(location, { id = 0 }).id
  local diagnostics = vim.fn.maparg("<leader>xX", "n", false, true).callback
  diagnostics()
  assert(vim.fn.getloclist(location, { id = 0 }).id == old)
  local ns = vim.api.nvim_create_namespace("Regression diagnostics")
  vim.diagnostic.set(ns, 0, { { lnum = 0, col = 0, message = "test warning" } })
  diagnostics()
  assert(vim.fn.getloclist(location, { title = 0 }).title == "Buffer diagnostics")
  assert(vim.fn.getloclist(location, { id = old, title = 0, size = 0 }).size == 1)

  local lua = write("fold.lua", "if true then\n  print('fold')\nend")
  vim.cmd.edit(lua)
  assert(vim.wo.foldmethod == "expr" and vim.wo.foldlevel == 99)
  -- Tree-sitter computes folds asynchronously; wait before trying to close one.
  assert(vim.wait(5000, function() return vim.fn.foldlevel(1) > 0 end), "Lua fold did not become available")
  vim.cmd.normal({ args = { "zc" }, bang = true })
  assert(vim.fn.foldclosed(1) == 1)
end

local ok, err = xpcall(run, debug.traceback)
vim.fn.delete(root, "rf")
if not ok then
  vim.api.nvim_err_writeln(err)
  vim.cmd.cquit()
end
print("Neovim regression tests passed")
vim.cmd.qa({ bang = true })
