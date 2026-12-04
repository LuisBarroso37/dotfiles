-- The dialect comes from sqlfluff itself: a project's .sqlfluff wins, and the
-- user default in ~/.sqlfluff (home/dot_sqlfluff) is postgres.
return {
  {
    "stevearc/conform.nvim",
    opts = {
      formatters = {
        sqlfluff = {
          require_cwd = false,
          -- LazyVim's sql extra hard-codes --dialect=ansi here.
          args = { "format", "-" },
        },
      },
    },
  },
}
