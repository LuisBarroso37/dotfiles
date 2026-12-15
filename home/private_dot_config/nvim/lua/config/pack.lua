local function gh(repo)
  return "https://github.com/" .. repo .. ".git"
end

-- Neovim 0.13 uses vim.async to install and update plugins in parallel.
vim.pack.add({
  { src = gh("catppuccin/nvim"), name = "catppuccin" },
  { src = gh("saghen/blink.cmp"), version = vim.version.range("1.*") },
  { src = gh("nvim-treesitter/nvim-treesitter"), version = "main" },
  { src = gh("nvim-treesitter/nvim-treesitter-textobjects"), version = "main" },
  gh("mrcjkb/rustaceanvim"),
  gh("nvim-mini/mini.nvim"),
  gh("nvim-lualine/lualine.nvim"),
  gh("akinsho/bufferline.nvim"),
  gh("MunifTanjim/nui.nvim"),
  gh("folke/noice.nvim"),
  gh("folke/snacks.nvim"),
  gh("folke/which-key.nvim"),
  gh("folke/persistence.nvim"),
  gh("folke/todo-comments.nvim"),
  gh("folke/ts-comments.nvim"),
  gh("folke/lazydev.nvim"),
  gh("nvim-lua/plenary.nvim"),
  gh("MagicDuck/grug-far.nvim"),
  gh("lewis6991/gitsigns.nvim"),
  gh("petertriho/nvim-scrollbar"),
  gh("CoreyKaylor/diffbandit.nvim"),
  gh("stevearc/conform.nvim"),
  gh("mfussenegger/nvim-lint"),
  gh("mason-org/mason.nvim"),
  gh("mason-org/mason-lspconfig.nvim"),
  gh("neovim/nvim-lspconfig"),
  gh("b0o/SchemaStore.nvim"),
  gh("rafamadriz/friendly-snippets"),
  gh("windwp/nvim-ts-autotag"),
  gh("Saecki/crates.nvim"),
  gh("MeanderingProgrammer/render-markdown.nvim"),
}, { confirm = false })
