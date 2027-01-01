-- Keep optional CLI tools private to Neovim. Prefer existing Linux packages.
local tools = vim.fn.stdpath("data") .. "/ide-tools/bin"
if vim.fn.isdirectory(tools) == 1 then vim.env.PATH = vim.env.PATH .. ":" .. tools end

-- Use native signs and numbers. Avoid evaluating a Lua status column for every row.
vim.opt.statuscolumn = ""
vim.opt.signcolumn = "yes"
vim.g.snacks_animate = false
-- Keep Trouble available on demand without fetching document symbols for lualine.
vim.g.trouble_lualine = false

-- Use four spaces per indentation level.
vim.opt.tabstop = 4
vim.opt.softtabstop = 4
vim.opt.shiftwidth = 4
vim.opt.expandtab = true
-- Display spaces as middle dots when 'list' is enabled.
vim.opt.listchars = "space:·"
-- Keep formatting manual.
vim.g.autoformat = false
vim.opt.relativenumber = false
vim.opt.fillchars = {
    vert = "▕",
    diff = " ",
}

vim.g.clipboard = require("editor.clipboard")
vim.opt.clipboard = "unnamedplus"
