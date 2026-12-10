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

local function report_format_error(err)
  if err then
    vim.notify(err, vim.log.levels.ERROR)
  end
end

local function format(buf)
  -- Run ESLint fixes independently, even when Prettier is available.
  if #vim.lsp.get_clients({ bufnr = buf, name = "eslint", method = "textDocument/formatting" }) > 0 then
    conform.format({
      bufnr = buf,
      formatters = {},
      lsp_format = "prefer",
      name = "eslint",
      timeout_ms = vim.g.eslint_format_timeout_ms,
      quiet = true,
    }, report_format_error)
  end
  conform.format({ bufnr = buf, filter = exclude_eslint, quiet = true }, report_format_error)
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
-- The upstream parser publishes other files' errors on the current buffer.
require("config.patched")("lint.linters.terraform_validate", {
  {
    "for _, new_diagnostic in ipairs(diagnostics) do",
    "for _, new_diagnostic in ipairs(diagnostics) do\n        if new_diagnostic.range == nil or new_diagnostic.range.filename == buf_path then",
  },
  {
    "table.insert(diagnostics_to_show, rewritten_diagnostic)",
    [[if new_diagnostic.range == nil and new_diagnostic.severity == 'error' then
          rewritten_diagnostic.user_data = { file_error = true }
        end
        table.insert(diagnostics_to_show, rewritten_diagnostic)
        end]],
  },
})
lint.linters.golangcilint = function()
  local linter = require("lint.linters.golangcilint")
  if linter.args then
    linter.args[#linter.args] = function()
      local filename = vim.api.nvim_buf_get_name(0)
      return vim.fs.root(0, "go.mod") and vim.fs.dirname(filename) or filename
    end
  end
  local parse = linter.parser
  return vim.tbl_extend("force", linter, {
    parser = function(output, bufnr, cwd)
      local diagnostics = parse(output, bufnr, cwd)
      for _, diagnostic in ipairs(diagnostics) do
        if diagnostic.source == "typecheck" then
          diagnostic.severity = vim.diagnostic.severity.ERROR
        end
      end
      local report = output ~= "" and vim.json.decode(output).Report
      local message = type(report) == "table" and report.Error
      if type(message) == "string" and message ~= "" then
        table.insert(diagnostics, {
          lnum = 0,
          col = 0,
          severity = vim.diagnostic.severity.ERROR,
          source = "golangci-lint",
          message = message,
          user_data = { file_error = true },
        })
      end
      return diagnostics
    end,
  })
end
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
  go = { "golangcilint" },
  markdown = { "markdownlint-cli2" },
  mysql = { "sqlfluff" },
  plsql = { "sqlfluff" },
  sql = { "sqlfluff" },
  terraform = { "terraform_validate" },
  tf = { "terraform_validate" },
}

local lint_roots = {
  hadolint = { ".hadolint.yaml", ".hadolint.yml" },
  ["markdownlint-cli2"] = {
    ".markdownlint-cli2.jsonc",
    ".markdownlint-cli2.yaml",
    ".markdownlint-cli2.cjs",
    ".markdownlint-cli2.mjs",
    ".markdownlint.jsonc",
    ".markdownlint.json",
    ".markdownlint.yaml",
    ".markdownlint.yml",
    ".markdownlint.cjs",
    ".markdownlint.mjs",
  },
}
local lint_findings_output = {
  hadolint = "[",
  ["markdownlint-cli2"] = "",
  sqlfluff = "[",
  terraform_validate = "{",
}

local function capture_linter_error(linter)
  local roots = lint_roots[linter.name]
  if roots then
    local directory = vim.fs.dirname(vim.api.nvim_buf_get_name(0))
    linter.cwd = vim.fs.root(0, roots)
      or vim.fs.root(0, ".git")
      or (vim.fn.isdirectory(directory) == 1 and directory or nil)
  end

  local command, stream, parse = linter.cmd, linter.stream or "stdout", linter.parser
  -- Keep the parser's stream intact, then append the exit status and command errors.
  local capture = [[
    # nvim-lint starts this shell in its own process group and signals only the shell.
    trap 'trap "" TERM; kill -TERM "-$$"; exit 130' INT TERM
    exec 3>&1 4<&0
    (
      stream=$1
      shift
      if [ "$stream" = stderr ]; then
        error=$("$@" 2>&1 >/dev/null)
      else
        error=$("$@" 2>&1 >&3)
      fi
      printf '\000%s\n%s' "$?" "$error"
    ) <&4 &
    wait "$!"
  ]]
  linter.args = vim.list_extend({ "-c", capture, "lint", stream, command }, linter.args or {})
  linter.cmd = "sh"
  linter.stream = "stdout"
  linter.parser = function(output, buf, cwd)
    local stdout, status, stderr = output:match("^(.-)%z(%d+)\n(.*)$")
    if not status then
      error("Missing exit status from " .. command)
    end
    local input = stream == "stderr" and stderr or stdout
    local parsed, diagnostics = true, {}
    if input ~= "" then
      parsed, diagnostics = pcall(parse, input, buf, cwd)
    end
    local reported = parsed
      and vim.iter(diagnostics):any(function(diagnostic)
        return vim.tbl_get(diagnostic, "user_data", "file_error") == true
      end)
    local prefix = lint_findings_output[linter.name]
    local normal_exit = status == "0" or status == "1" and prefix and vim.startswith(vim.trim(stdout), prefix)
    if reported or parsed and normal_exit and (linter.name ~= "hadolint" or stderr == "") then
      return diagnostics
    end

    local details = vim.trim(stderr ~= "" and stderr or stdout)
    local message = details:match("\n([^\n]+)$") or details
    if linter.name == "markdownlint-cli2" then
      message = details:match("(Error:[^\n]+)") or message
    elseif linter.name == "hadolint" then
      message = (details:match("^[^\n]+") or message):gsub('^"', ""):gsub("\\n.*$", "")
    end
    if not parsed then
      message = details == "" and tostring(diagnostics) or message
      diagnostics = {}
    end
    table.insert(diagnostics, {
      lnum = 0,
      col = 0,
      severity = vim.diagnostic.severity.ERROR,
      source = command,
      message = message ~= "" and message or ("Exited with code " .. status),
      user_data = { file_error = true },
    })
    return diagnostics
  end
  return linter
end

vim.api.nvim_create_autocmd("DiagnosticChanged", {
  group = group,
  callback = function(event)
    local previous = vim.b[event.buf].lint_failures or {}
    local failures = {}
    for _, diagnostic in ipairs(vim.diagnostic.get(event.buf)) do
      if vim.tbl_get(diagnostic, "user_data", "file_error") == true then
        local message = diagnostic.source .. ": " .. diagnostic.message
        if not previous[message] and not failures[message] then
          vim.notify(message, vim.log.levels.ERROR)
        end
        failures[message] = true
      end
    end
    vim.b[event.buf].lint_failures = failures
  end,
})

vim.api.nvim_create_autocmd({ "FileType", "BufWritePost", "InsertLeave" }, {
  group = group,
  callback = function(event)
    if vim.bo[event.buf].buftype == "" and vim.api.nvim_buf_get_name(event.buf) ~= "" then
      vim.api.nvim_buf_call(event.buf, function()
        local cwd
        if vim.bo[event.buf].filetype == "go" then
          cwd = vim.fs.root(event.buf, "go.mod") or vim.fs.dirname(vim.api.nvim_buf_get_name(event.buf))
        end
        lint.try_lint(nil, {
          cwd = cwd,
          filter = event.event ~= "BufWritePost" and "stdin" or nil,
          wrap_linter = capture_linter_error,
        })
      end)
    end
  end,
})
