require("gitsigns").setup({
  on_attach = function(buf)
    local gs = require("gitsigns")
    local maps = {
      ["<leader>gtd"] = { gs.toggle_deleted, "Toggle deleted lines (inline)" },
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
require("diffview").setup({ enhanced_diff_hl = true })

vim.keymap.set("n", "<leader>gr", function()
  local root = vim.fs.root(0, ".git") or vim.uv.cwd()
  for _, ref in ipairs({ "main", "origin/main" }) do
    local result = vim.system({ "git", "merge-base", ref, "HEAD" }, { cwd = root }):wait()
    if result.code == 0 then
      vim.cmd.DiffviewOpen({ args = { "-C=" .. vim.fn.fnameescape(root), vim.trim(result.stdout) } })
      return
    end
  end
  vim.notify("Diffview: no merge-base with main / origin/main", vim.log.levels.ERROR)
end, { desc = "Review branch vs main (tracked, incl. committed)" })

vim.keymap.set("n", "<leader>gv", "<cmd>DiffviewOpen<cr>", { desc = "Uncommitted changes (incl. untracked)" })
vim.keymap.set("n", "<leader>gV", "<cmd>DiffviewClose<cr>", { desc = "Diffview: close" })
vim.keymap.set(
  "n",
  "<leader>gH",
  "<cmd>DiffviewFileHistory --follow %<cr>",
  { desc = "History: file (follow renames)" }
)
vim.keymap.set("x", "<leader>gH", "<Esc><cmd>'<,'>DiffviewFileHistory<cr>", { desc = "History: selected range" })
vim.keymap.set("n", "<leader>gA", "<cmd>DiffviewFileHistory<cr>", { desc = "History: whole repo" })
