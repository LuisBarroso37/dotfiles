local ai = require("mini.ai")
ai.setup({
  n_lines = 500,
  custom_textobjects = {
    f = ai.gen_spec.treesitter({ a = "@function.outer", i = "@function.inner" }),
    c = ai.gen_spec.treesitter({ a = "@class.outer", i = "@class.inner" }),
    o = ai.gen_spec.treesitter({
      a = { "@block.outer", "@conditional.outer", "@loop.outer" },
      i = { "@block.inner", "@conditional.inner", "@loop.inner" },
    }),
    u = ai.gen_spec.function_call(),
    U = ai.gen_spec.function_call({ name_pattern = "[%w_]" }),
  },
})
-- Remove each patch when MiniFiles implements the corresponding fix upstream.
local files = require("config.patched")("mini.files", {
  {
    "-- Use `gsub('^' ...)` to also take into account directory renames\n  local new_name = cur_name:gsub('^' .. vim.pesc(from), to)",
    [[if cur_name ~= from and not vim.startswith(cur_name, from .. '/') then return end
  local new_name = to .. cur_name:sub(#from + 1)]],
  },
  {
    "local to = is_trash and H.fs_child_path(trash_dir, H.fs_get_basename(p)) or nil",
    [[local to = is_trash and H.fs_child_path(
      H.fs_child_path(trash_dir, vim.fn.sha256(vim.uv.random(16))), H.fs_get_basename(p)) or nil]],
  },
  { "  pcall(vim.fn.delete, to, 'rf')\n  -- Move to trash", "  -- Move to trash" },
  {
    "if success then success = pcall(vim.fn.delete, from, 'rf') end\n    if not success then pcall(vim.fn.delete, to, 'rf') end",
    [[if success then
      -- Keep the complete copy if removing the source fails partway through.
      success = vim.fn.delete(from, 'rf') == 0
    else
      pcall(vim.fn.delete, to, 'rf')
    end]],
  },
  {
    "if is_rename and d.action == 'rename' then",
    "if is_rename and (d.action == 'rename' or d.action == 'move') then",
  },
})
files.setup({ options = { use_as_default_explorer = false, permanent_delete = false } })
require("mini.pairs").setup()
require("mini.surround").setup()
vim.keymap.set("n", "sn", MiniSurround.update_n_lines, { desc = "Set surround search range" })

require("grug-far").setup({ headerMaxWidth = 80 })
require("persistence").setup()
require("todo-comments").setup()
require("ts-comments").setup()
require("nvim-ts-autotag").setup()
require("crates").setup({
  completion = { crates = { enabled = true } },
  lsp = { enabled = true, actions = true, completion = true, hover = true },
})

vim.filetype.add({
  extension = { gotmpl = "gotmpl", mdx = "markdown.mdx" },
  filename = {
    ["compose.yaml"] = "yaml.docker-compose",
    ["compose.yml"] = "yaml.docker-compose",
    ["docker-compose.yaml"] = "yaml.docker-compose",
    ["docker-compose.yml"] = "yaml.docker-compose",
  },
  pattern = {
    ["compose%.override%.ya?ml"] = "yaml.docker-compose",
    ["docker%-compose%.override%.ya?ml"] = "yaml.docker-compose",
  },
})

local group = vim.api.nvim_create_augroup("Editor", { clear = true })
vim.api.nvim_create_autocmd("FileType", {
  group = group,
  callback = function(event)
    pcall(vim.treesitter.start, event.buf)
    if event.match == "sql" then
      -- SQL keyword completion reads Vim syntax groups.
      vim.bo[event.buf].syntax = "sql"
    end
  end,
})
vim.api.nvim_create_autocmd({ "FileType", "BufWinEnter" }, {
  group = group,
  callback = function(event)
    local lang = vim.treesitter.language.get_lang(vim.bo[event.buf].filetype)
    local ok, query = pcall(vim.treesitter.query.get, lang, "folds")
    if ok and query then
      for _, win in ipairs(vim.fn.win_findbuf(event.buf)) do
        local options = vim.wo[win][0]
        local expr = options.foldexpr
        if
          options.foldmethod == "manual"
          and (expr == "0" or expr == vim.treesitter.foldexpr or expr == "v:lua.vim.treesitter.foldexpr()")
        then
          options.foldexpr = vim.treesitter.foldexpr
          options.foldmethod = "expr"
        end
      end
    end
  end,
})
vim.api.nvim_create_autocmd("UIEnter", {
  group = group,
  once = true,
  callback = function()
    if vim.env.NVIM_OFFLINE_CHECK or vim.fn.executable("tree-sitter") ~= 1 then
      return
    end
    require("nvim-treesitter").install({
      "angular",
      "bash",
      "c",
      "css",
      "dockerfile",
      "go",
      "gomod",
      "gosum",
      "gowork",
      "hcl",
      "html",
      "javascript",
      "jsdoc",
      "json",
      "json5",
      "lua",
      "luadoc",
      "markdown",
      "markdown_inline",
      "query",
      "regex",
      "ron",
      "rust",
      "scss",
      "sql",
      "terraform",
      "toml",
      "tsx",
      "typescript",
      "vim",
      "vimdoc",
      "xml",
      "yaml",
    })
  end,
})
vim.api.nvim_create_autocmd({ "TextYankPost", "TextPutPost" }, {
  group = group,
  callback = function()
    vim.hl.hl_op()
  end,
})
vim.api.nvim_create_autocmd("BufReadPost", {
  group = group,
  callback = function(event)
    local mark = vim.api.nvim_buf_get_mark(event.buf, '"')
    if
      vim.bo[event.buf].filetype ~= "gitcommit"
      and mark[1] > 0
      and mark[1] <= vim.api.nvim_buf_line_count(event.buf)
    then
      pcall(vim.api.nvim_win_set_cursor, 0, mark)
    end
  end,
})
vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = { "markdown", "markdown.mdx", "text", "gitcommit" },
  callback = function()
    vim.opt_local.wrap = true
    vim.opt_local.spell = true
  end,
})
