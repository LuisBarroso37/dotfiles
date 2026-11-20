-- Both native smooth scrolling and snacks.scroll interfere with <C-d>zz / <C-u>zz centering.
vim.opt.smoothscroll = false

-- LazyVim disables built-in SQL completion, so its arrow-key maps must also be disabled.
vim.g.omni_sql_no_default_maps = true

-- Keep project-specific configuration in local files. Neovim requires trust before loading them.
vim.o.exrc = true
