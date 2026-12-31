-- Keep optional CLI tools private to Neovim. Prefer existing Linux packages.
local tools = vim.fn.stdpath("data") .. "/ide-tools/bin"
if vim.fn.isdirectory(tools) == 1 then vim.env.PATH = vim.env.PATH .. ":" .. tools end

-- Options are automatically loaded before lazy.nvim startup
-- Default options that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/options.lua
-- Add any additional options here

-- Use native signs and numbers. Avoid evaluating a Lua status column for every row.
vim.opt.statuscolumn = ""
vim.opt.signcolumn = "yes"
vim.g.snacks_animate = false
-- Keep Trouble available on demand without fetching document symbols for lualine.
vim.g.trouble_lualine = false

-- 缩进4个空格等于一个Tab
vim.opt.tabstop = 4
vim.opt.softtabstop = 4
-- >> << 时移动长度
vim.opt.shiftwidth = 4
-- 空格替代tab
vim.opt.expandtab = true
-- 不可见字符的显示，这里只把空格显示为一个点
vim.opt.listchars = "space:·"
-- 关闭自动 format
vim.g.autoformat = false
vim.opt.relativenumber = false
vim.opt.fillchars = {
    vert = "▕", -- alternatives │
    diff = " ", -- alternatives = ⣿ ░ ─
}

vim.g.clipboard = require("config.clipboard")
vim.opt.clipboard = "unnamedplus"
