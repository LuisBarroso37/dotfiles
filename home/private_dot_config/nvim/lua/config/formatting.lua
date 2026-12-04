local prettier_filetypes = {
  "javascript",
  "javascriptreact",
  "typescript",
  "typescriptreact",
  "json",
  "jsonc",
  "html",
  "htmlangular",
  "css",
  "scss",
  "yaml",
  "markdown",
  "markdown.mdx",
}
local formatters = {
  fish = { "fish_indent" },
  go = { "goimports", "gofumpt" },
  hcl = { "packer_fmt" },
  lua = { "stylua" },
  sh = { "shfmt" },
  sql = { "sqlfluff" },
  mysql = { "sqlfluff" },
  plsql = { "sqlfluff" },
  terraform = { "terraform_fmt" },
  tf = { "terraform_fmt" },
  ["terraform-vars"] = { "terraform_fmt" },
}
for _, ft in ipairs(prettier_filetypes) do
  -- A missing project Prettier must never fall back to vtsls or jsonls.
  formatters[ft] = { "prettier", lsp_format = "never" }
end
vim.list_extend(formatters.markdown, { "markdownlint-cli2", "markdown-toc" })
formatters["markdown.mdx"] = formatters.markdown

-- Skip non-object package.json values while searching for a Prettier configuration.
require("config.patched")("conform.formatters.prettierd", {
  {
    "return package_data and package_data.prettier and true or false",
    "return type(package_data) == 'table' and not not package_data.prettier",
  },
})

local function exclude_eslint(client)
  return client.name ~= "eslint"
end

local conform = require("conform")
conform.setup({
  default_format_opts = {
    lsp_format = "fallback",
    timeout_ms = 3000,
  },
  notify_no_formatters = false,
  formatters_by_ft = formatters,
  formatters = {
    prettier = { require_cwd = true },
    sqlfluff = { args = { "format", "--stdin-filename", "$FILENAME", "-" } },
    injected = { options = { ignore_errors = true } },
    ["markdownlint-cli2"] = {
      condition = function(_, ctx)
        return vim.iter(vim.diagnostic.get(ctx.buf)):any(function(d)
          return d.source == "markdownlint"
        end)
      end,
    },
    ["markdown-toc"] = {
      condition = function(_, ctx)
        return vim.iter(vim.api.nvim_buf_get_lines(ctx.buf, 0, -1, false)):any(function(line)
          return line:find("<!-- toc -->", 1, true) ~= nil
        end)
      end,
    },
  },
})
function ConformFormatExpr()
  return conform.formatexpr({ filter = exclude_eslint })
end
vim.o.formatexpr = "v:lua.ConformFormatExpr()"

local function format(buf)
  -- Run ESLint fixes independently, even when Prettier is available.
  if #vim.lsp.get_clients({ bufnr = buf, name = "eslint", method = "textDocument/formatting" }) > 0 then
    conform.format({
      bufnr = buf,
      formatters = {},
      lsp_format = "prefer",
      name = "eslint",
      timeout_ms = vim.g.eslint_format_timeout_ms,
    })
  end
  conform.format({ bufnr = buf, filter = exclude_eslint })
end

local function format_enabled(buf)
  local enabled = vim.b[buf].autoformat
  if enabled ~= nil then
    return enabled
  end
  return vim.g.autoformat ~= false
end

local group = vim.api.nvim_create_augroup("FormatAndLint", { clear = true })
vim.api.nvim_create_autocmd("BufWritePre", {
  group = group,
  callback = function(event)
    if vim.bo[event.buf].buftype == "" and format_enabled(event.buf) then
      format(event.buf)
    end
  end,
})
vim.keymap.set({ "n", "x" }, "<leader>cf", function()
  format(vim.api.nvim_get_current_buf())
end, { desc = "Format file" })
vim.keymap.set({ "n", "x" }, "<leader>cF", function()
  conform.format({ formatters = { "injected" }, lsp_format = "never" })
end, { desc = "Format embedded code" })
Snacks.toggle({
  name = "Format on save",
  get = function()
    return vim.g.autoformat ~= false
  end,
  set = function(state)
    vim.g.autoformat = state
    vim.b.autoformat = nil
  end,
}):map("<leader>uf")
Snacks.toggle({
  name = "Format this buffer on save",
  get = function()
    return format_enabled(0)
  end,
  set = function(state)
    vim.b.autoformat = state
  end,
}):map("<leader>uF")

local lint = require("lint")
lint.linters.sqlfluff.args = {
  "lint",
  "--format=json",
  "--stdin-filename",
  function()
    return vim.api.nvim_buf_get_name(0)
  end,
  "-",
}
lint.linters_by_ft = {
  dockerfile = { "hadolint" },
  fish = { "fish" },
  go = { "golangcilint" },
  markdown = { "markdownlint-cli2" },
  mysql = { "sqlfluff" },
  plsql = { "sqlfluff" },
  sql = { "sqlfluff" },
  terraform = { "terraform_validate" },
  tf = { "terraform_validate" },
}
vim.api.nvim_create_autocmd({ "FileType", "BufWritePost", "InsertLeave" }, {
  group = group,
  callback = function(event)
    if vim.bo[event.buf].buftype == "" and vim.api.nvim_buf_get_name(event.buf) ~= "" then
      vim.api.nvim_buf_call(event.buf, function()
        lint.try_lint(nil, { ignore_errors = true })
      end)
    end
  end,
})
