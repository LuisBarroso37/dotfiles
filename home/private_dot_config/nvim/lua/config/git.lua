require("gitsigns").setup({
  on_attach = function(buf)
    local gs = require("gitsigns")
    local maps = {
      ["<leader>gtd"] = { gs.preview_hunk_inline, "Preview hunk inline" },
      ["<leader>gtw"] = { gs.toggle_word_diff, "Toggle word diff" },
      ["<leader>ghp"] = { gs.preview_hunk_inline, "Preview hunk inline" },
      ["<leader>ghs"] = { gs.stage_hunk, "Stage hunk" },
      ["<leader>ghr"] = { gs.reset_hunk, "Reset hunk" },
    }
    for lhs, map in pairs(maps) do
      vim.keymap.set("n", lhs, map[1], { buffer = buf, desc = map[2] })
    end
    vim.keymap.set("x", "<leader>ghs", ":Gitsigns stage_hunk<cr>", { buffer = buf, desc = "Stage selected lines" })
    vim.keymap.set("x", "<leader>ghr", ":Gitsigns reset_hunk<cr>", { buffer = buf, desc = "Reset selected lines" })
    for _, key in ipairs({ "]h", "[h" }) do
      vim.keymap.set("n", key, function()
        if vim.wo.diff then
          vim.cmd.normal({ key:sub(1, 1) .. "c", bang = true })
        else
          gs.nav_hunk(key == "]h" and "next" or "prev")
        end
      end, { buffer = buf, desc = "Navigate Git hunks" })
    end
  end,
})

require("scrollbar").setup({
  exclude = { filetypes = { snacks_dashboard = true } },
  providers = { gitsigns = true },
})
local diffbandit = require("diffbandit")
diffbandit.setup({
  actions = { keys = { toggle_stage = "gs" } },
  git = { panel = { keys = { toggle_stage = "g<Space>", toggle_amend = "gS" } } },
})

local function open_diffbandit(args)
  local root = vim.fs.root(0, ".git") or vim.uv.cwd()
  local view, err = diffbandit.launch(args, { cwd = root })
  if not view and err then
    vim.notify("DiffBandit: " .. err, vim.log.levels.WARN)
  end
end

vim.keymap.set("n", "<leader>gr", function()
  open_diffbandit({ "compare", "--no-untracked" })
end, { desc = "Review branch vs default branch (tracked, incl. committed)" })
vim.keymap.set("n", "<leader>gv", function()
  open_diffbandit({})
end, { desc = "Uncommitted changes (incl. untracked)" })
vim.keymap.set("n", "<leader>gV", "<cmd>DiffBanditClose<cr>", { desc = "DiffBandit: close" })
vim.keymap.set("n", "<leader>gH", function()
  local root = vim.fs.root(0, ".git")
  local path = root and vim.fs.relpath(root, vim.api.nvim_buf_get_name(0))
  if not path then
    vim.notify("DiffBandit: open a file in a Git repository first", vim.log.levels.WARN)
    return
  end
  local view, err = diffbandit.git_log({ root = root, pathspecs = { path } })
  if not view and err then
    vim.notify("DiffBandit: " .. err, vim.log.levels.WARN)
  end
end, { desc = "History: current file" })
vim.keymap.set("n", "<leader>gA", "<cmd>DiffBanditGitLog<cr>", { desc = "History: whole repo" })
