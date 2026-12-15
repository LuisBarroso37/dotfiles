-- Run with the dotfiles configuration loaded in an isolated Neovim profile.
-- Start after VimEnter: -c 'autocmd VimEnter * ++once lua vim.schedule(function() dofile("tests/neovim-regressions.lua") end)'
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
  assert(vim.v.vim_did_enter == 1, "Run the suite after VimEnter so OptionSet is active")
  assert(vim.fn.has("nvim-0.13") == 1 and vim.o.autoread and vim.o.scrolloffpad == 1)
  assert(vim.g.loaded_netrwPlugin == 1 and vim.fn.exists(":Explore") == 0, "netrw must stay disabled")
  local terminal = vim.fn.maparg("<C-/>", "n", false, true)
  local terminal_alias = vim.fn.maparg("<C-_>", "n", false, true)
  assert(type(terminal.callback) == "function" and terminal.callback == terminal_alias.callback and terminal.desc == terminal_alias.desc)
  local multicursor = vim.api.nvim_create_namespace("nvim.multicursor")
  local function cursors()
    return vim.api.nvim_buf_get_extmarks(0, multicursor, 0, -1, {})
  end
  local function keys(input)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(input, true, false, true), "xt", false)
  end
  vim.cmd.enew()
  local editing = vim.api.nvim_get_current_buf()
  assert(vim.wait(1000, function() return vim.o.showtabline == 0 end))
  vim.api.nvim_buf_set_lines(editing, 0, -1, false, { "one", "one" })
  assert(vim.wait(1000, function() return vim.o.showtabline == 2 end), "Edits must show the tab bar")
  vim.bo[editing].modified = false
  assert(vim.wait(1000, function() return vim.o.showtabline == 0 end), "Clearing modified must hide the unnamed buffer's tab bar")
  keys("gg0Qj0iX<Esc>")
  assert(vim.deep_equal(vim.api.nvim_buf_get_lines(editing, 0, -1, false), { "Xone", "Xone" }))
  assert(#cursors() > 0)
  -- Reload while cursors are active: the mapping must not capture its own description.
  dofile(vim.fn.stdpath("config") .. "/lua/config/keymaps.lua")
  dofile(vim.fn.stdpath("config") .. "/lua/config/keymaps.lua")
  vim.v.hlsearch = 1
  keys("<C-l>")
  assert(#cursors() == 0 and vim.api.nvim_get_current_buf() == editing)
  assert(vim.v.hlsearch == 0, "Clearing cursors must also clear search highlighting")
  assert(vim.deep_equal(vim.api.nvim_buf_get_lines(editing, 0, -1, false), { "Xone", "Xone" }), "Clearing cursors must not change text")
  keys("gQ")
  assert(#cursors() > 0, "gQ must restore the cleared cursors")
  keys("<C-l>")
  assert(#cursors() == 0)
  keys("gg0zq*iY<Esc>")
  assert(vim.deep_equal(vim.api.nvim_buf_get_lines(editing, 0, -1, false), { "YXone", "YXone" }))
  keys("<C-l>")
  assert(#cursors() == 0)
  vim.cmd.enew({ bang = true })
  local other = vim.api.nvim_get_current_buf()
  vim.api.nvim_set_current_buf(editing)
  vim.api.nvim_eval_statusline(vim.o.tabline, { use_tabline = true })
  keys("<C-l>")
  assert(vim.api.nvim_get_current_buf() == other, "Ctrl+l must still cycle buffers without multicursors")
  vim.api.nvim_buf_delete(editing, { force = true })

  local watched = write("watch.txt", "before")
  local old_time = os.time() - 2
  assert(vim.uv.fs_utime(watched, old_time, old_time))
  vim.cmd.edit(watched)
  local watched_buffer = vim.api.nvim_get_current_buf()
  vim.defer_fn(function() write("watch.txt", "after external edit") end, 100)
  assert(vim.wait(5000, function()
    return vim.api.nvim_buf_get_lines(watched_buffer, 0, 1, false)[1] == "after external edit"
  end), "The file watcher must reload external edits without :checktime")
  vim.cmd.edit(root)
  assert(vim.bo.filetype == "directory", "The built-in directory browser must remain available")

  vim.cmd.enew()
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "highlight me" })
  local conform = require("conform")
  local original_formatexpr, called = conform.formatexpr, false
  conform.formatexpr = function(opts)
    called = true
    assert(vim.v.lnum == 1 and vim.v.count == 1)
    assert(not opts.filter({ name = "eslint" }) and opts.filter({ name = "lua_ls" }))
    return 0
  end
  assert(type(vim.o.formatexpr) == "function" and _G.ConformFormatExpr == nil)
  keys("gggqq")
  conform.formatexpr = original_formatexpr
  assert(called, "gq must call the native formatting callback")
  local highlight = vim.api.nvim_create_namespace("nvim.hl.events")
  keys('gg0"ayy')
  assert(#vim.api.nvim_buf_get_extmarks(0, highlight, 0, -1, {}) > 0, "Yanks must highlight the affected text")
  vim.api.nvim_buf_clear_namespace(0, highlight, 0, -1)
  keys('"ap')
  assert(#vim.api.nvim_buf_get_extmarks(0, highlight, 0, -1, {}) > 0, "Pastes must highlight the affected text")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(string.rep("line\n", 79) .. "line", "\n"))
  keys("G")
  vim.cmd.redraw()
  assert(vim.o.scrolloff == 4 and vim.fn.winline() <= vim.api.nvim_win_get_height(0) - 4, "The last line must retain a four-line scroll margin")
  vim.cmd.bdelete({ bang = true })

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

  local first_text, second_text = root .. ":first", root .. ":second"
  local first = write("first/same", first_text)
  local second = write("second/same", second_text)
  change_file("first", "same", nil)
  change_file("second", "same", nil)
  assert(not vim.uv.fs_stat(first) and not vim.uv.fs_stat(second))
  local contents = {}
  for _, path in ipairs(vim.fn.glob(vim.fn.stdpath("data") .. "/mini.files/trash/*/same", false, true)) do
    contents[vim.fn.readfile(path)[1]] = true
  end
  assert(contents[first_text] and contents[second_text], "Trash must keep both copies from this run")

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
  assert(vim.wo.foldexpr == vim.treesitter.foldexpr, "Folds must use the native Lua callback")
  -- Tree-sitter computes folds asynchronously; wait before trying to close one.
  assert(vim.wait(5000, function() return vim.fn.foldlevel(1) > 0 end), "Lua fold did not become available")
  vim.cmd.normal({ args = { "zc" }, bang = true })
  assert(vim.fn.foldclosed(1) == 1)
  local custom_fold = function() return 0 end
  vim.wo.foldmethod = "manual"
  vim.wo.foldexpr = custom_fold
  vim.api.nvim_exec_autocmds("BufWinEnter", { buffer = 0 })
  assert(vim.wo.foldmethod == "manual" and vim.wo.foldexpr == custom_fold, "Custom fold expressions must remain unchanged")

  vim.wo.foldexpr = "0"
  vim.cmd.edit(write("sample.diff", "diff --git a/test b/test\n--- a/test\n+++ b/test\n@@ -1 +1 @@\n-before\n+after"))
  assert(vim.bo.filetype == "diff" and vim.treesitter.get_parser(0, "diff"):parse()[1])
  assert(vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()], "Diffs must retain Tree-sitter highlighting")
  assert(vim.wo.foldmethod == "expr" and vim.treesitter.query.get("diff", "folds"))

  local git_file = write("git/file.txt", "before\nkeep")
  local repo = vim.fs.dirname(git_file)
  local function git(...)
    local command = { "git", "-C", repo, "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false" }
    vim.list_extend(command, { ... })
    local result = vim.system(command, { text = true }):wait()
    assert(result.code == 0, result.stderr)
    return vim.trim(result.stdout)
  end
  git("init", "-q")
  git("add", "file.txt")
  git("-c", "user.name=Neovim test", "-c", "user.email=neovim@example.invalid", "commit", "-qm", "fixture")
  write("git/file.txt", "keep")
  vim.cmd.edit(git_file)
  assert(vim.wait(5000, function() return type(vim.fn.maparg("<leader>gtd", "n", false, true).callback) == "function" end), "Gitsigns must attach to the fixture")
  local preview = vim.fn.maparg("<leader>gtd", "n", false, true)
  assert(preview.callback == require("gitsigns").preview_hunk_inline)
  assert(preview.desc == "Preview hunk inline")
  local preview_namespace = vim.api.nvim_create_namespace("gitsigns_preview_inline")
  assert(vim.wait(5000, function()
    local hunks = require("gitsigns").get_hunks()
    return hunks and #hunks > 0
  end), "Gitsigns must find the deleted line")
  preview.callback()
  assert(vim.wait(5000, function() return #vim.api.nvim_buf_get_extmarks(0, preview_namespace, 0, -1, {}) > 0 end), "The replacement must preview deleted lines inline")

  local diffbandit = require("diffbandit")
  local view, err = diffbandit.launch({}, { cwd = repo })
  assert(view, err)
  local panel = vim.api.nvim_get_current_buf()
  assert(vim.api.nvim_buf_get_name(panel):find("diffbandit-changes-", 1, true))
  local stage = vim.fn.maparg("g<Space>", "n", false, true)
  assert(type(stage.callback) == "function" and stage.desc:find("Stage or unstage the selected file", 1, true), vim.inspect(stage))
  assert(vim.fn.maparg("gs", "n", false, true).desc:find("Skip current commit", 1, true))
  keys("g<Space>")
  assert(git("diff", "--cached", "--name-only") == "file.txt", "File staging must not run the skip action")
  diffbandit.close()
end

local ok, err = xpcall(run, debug.traceback)
vim.fn.delete(root, "rf")
if not ok then
  vim.api.nvim_err_writeln(err)
  vim.cmd.cquit()
end
print("Neovim regression tests passed")
vim.cmd.qa({ bang = true })
