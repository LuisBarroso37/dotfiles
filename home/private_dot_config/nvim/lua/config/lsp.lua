require("mason").setup()
require("lazydev").setup({ library = { { path = "${3rd}/luv/library", words = { "vim%.uv" } } } })

local blink = require("blink.cmp")
blink.setup({
  -- Keep the offline startup probe from downloading the native matcher.
  fuzzy = { implementation = vim.env.NVIM_OFFLINE_CHECK and "lua" or nil },
  keymap = { preset = "enter", ["<CR>"] = { "select_and_accept", "fallback" } },
  completion = {
    list = { selection = { preselect = true, auto_insert = false } },
    accept = { auto_brackets = { enabled = false } },
    documentation = { auto_show = true, auto_show_delay_ms = 200 },
    ghost_text = { enabled = true },
  },
  cmdline = {
    completion = {
      list = { selection = { preselect = false } },
      menu = {
        auto_show = function(ctx)
          return ctx.mode == "cmdwin" or vim.fn.getcmdtype() == ":"
        end,
      },
    },
  },
  sources = {
    per_filetype = {
      lua = { inherit_defaults = true, "lazydev" },
      sql = { inherit_defaults = true, "omni" },
    },
    providers = {
      lsp = { timeout_ms = 150 },
      lazydev = { name = "LazyDev", module = "lazydev.integrations.blink", score_offset = 100 },
      omni = {
        transform_items = function(ctx, items)
          if vim.bo[ctx.bufnr].omnifunc == "sqlcomplete#Complete" then
            for _, item in ipairs(items) do
              item.label = item.label:upper()
              item.textEdit.newText = item.textEdit.newText:upper()
              item.score_offset = 100
            end
          end
          return items
        end,
      },
    },
  },
})
local capabilities = blink.get_lsp_capabilities({
  workspace = { fileOperations = { willRename = true, didRename = true } },
})
vim.lsp.config("*", { capabilities = capabilities })

local ts_settings = {
  updateImportsOnFileMove = { enabled = "always" },
  suggest = { completeFunctionCalls = false },
}
vim.lsp.config("vtsls", {
  settings = {
    vtsls = { autoUseWorkspaceTsdk = true, experimental = { completion = { enableServerSideFuzzyMatch = true } } },
    typescript = ts_settings,
    javascript = ts_settings,
  },
})
vim.lsp.config("gopls", {
  settings = {
    gopls = {
      gofumpt = true,
      usePlaceholders = false,
      completeUnimported = true,
      staticcheck = true,
      templateExtensions = { "gotmpl" },
      analyses = { nilness = true, unusedparams = true, unusedwrite = true, useany = true },
      directoryFilters = { "-.git", "-.vscode", "-.idea", "-.vscode-test", "-node_modules" },
    },
  },
})
vim.lsp.config("jsonls", {
  before_init = function(_, config)
    config.settings.json.schemas = config.settings.json.schemas or {}
    vim.list_extend(config.settings.json.schemas, require("schemastore").json.schemas())
  end,
  settings = { json = { validate = { enable = true } } },
})

vim.g.rustaceanvim = {
  server = {
    capabilities = capabilities,
    default_settings = {
      ["rust-analyzer"] = {
        cargo = { allFeatures = true, buildScripts = { enable = true } },
        completion = { callable = { snippets = "none" } },
        files = { watcher = "client" },
      },
    },
    on_attach = function(_, buf)
      vim.keymap.set("n", "<leader>cR", "<cmd>RustLsp codeAction<cr>", { buffer = buf, desc = "Rust code action" })
    end,
  },
}

local servers = {
  "docker_compose_language_service",
  "dockerls",
  "eslint",
  "gopls",
  "jsonls",
  "lua_ls",
  "marksman",
  "terraformls",
  "vtsls",
}
if not vim.env.NVIM_OFFLINE_CHECK then
  require("mason-lspconfig").setup({ ensure_installed = servers, automatic_enable = servers })
end

vim.diagnostic.config({ severity_sort = true, virtual_text = { spacing = 4 }, float = { source = true } })
local function declaration()
  local buf = vim.api.nvim_get_current_buf()
  local client = vim.lsp.get_clients({ bufnr = buf, name = "vtsls" })[1]
  if not client then
    vim.lsp.buf.declaration()
    return
  end

  local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
  client:exec_cmd({
    command = "typescript.goToSourceDefinition",
    arguments = { params.textDocument.uri, params.position },
  }, { bufnr = buf }, function(err, locations)
    if err or not locations or #locations == 0 then
      vim.notify(err and err.message or "No source definition found", vim.log.levels.INFO)
    elseif #locations == 1 then
      vim.lsp.util.show_document(locations[1], client.offset_encoding, { focus = true })
    else
      vim.fn.setqflist({}, " ", {
        title = "Source definitions",
        items = vim.lsp.util.locations_to_items(locations, client.offset_encoding),
      })
      vim.cmd.copen()
    end
  end)
end

local actions = {
  gd = { vim.lsp.buf.definition, "Go to definition" },
  gD = { declaration, "Go to declaration or source definition" },
  gI = { vim.lsp.buf.implementation, "Go to implementation" },
  gy = { vim.lsp.buf.type_definition, "Go to type definition" },
  gr = { vim.lsp.buf.references, "Find references" },
  gK = { vim.lsp.buf.signature_help, "Signature help" },
  ["<leader>cr"] = { vim.lsp.buf.rename, "Rename symbol" },
}
vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("LspKeymaps", { clear = true }),
  callback = function(event)
    vim.keymap.set({ "n", "x" }, "<leader>ca", vim.lsp.buf.code_action, { buffer = event.buf, desc = "Code action" })
    for lhs, action in pairs(actions) do
      vim.keymap.set("n", lhs, action[1], { buffer = event.buf, desc = action[2] })
    end
  end,
})
