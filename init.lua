-- Use English messages in Neovim. Keep the original locale for child processes.
local all, messages = vim.env.LC_ALL, vim.env.LC_MESSAGES
vim.cmd("language messages C")
vim.env.LC_ALL, vim.env.LC_MESSAGES = all, messages

-- Load lazy.nvim and the LazyVim plugin specifications.
if require("config.lazy") == false then return end

-- Register before opening the first file. LazyVim loads config.autocmds later.
require("ide.commands")
local group = vim.api.nvim_create_augroup("IDEAttach", { clear = true })
vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = { "c", "cpp" },
    callback = function(event) require("ide.cpp.navigation").attach(event) end,
})
vim.api.nvim_create_autocmd("LspAttach", {
    group = group,
    callback = function(event) require("editor.references").attach(event) end,
})
