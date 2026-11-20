return {
  {
    "stevearc/conform.nvim",
    opts = {
      formatters = {
        sqlfluff = {
          require_cwd = false,
          args = { "format", "--dialect=postgres", "-" },
        },
      },
    },
  },
  {
    "mfussenegger/nvim-lint",
    opts = {
      linters = {
        sqlfluff = {
          args = { "lint", "--dialect=postgres", "--format=json", "-" },
        },
      },
    },
  },
}
