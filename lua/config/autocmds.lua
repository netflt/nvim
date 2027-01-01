-- LazyVim's resize hook visits every tab and equalizes even manually sized
-- panes. Let Neovim resize the visible layout. Ctrl-W = stays available.
if vim.fn.exists("#lazyvim_resize_splits#VimResized") == 1 then
    vim.api.nvim_clear_autocmds({ group = "lazyvim_resize_splits", event = "VimResized" })
end

local group = vim.api.nvim_create_augroup("global_performance", { clear = true })
vim.api.nvim_create_autocmd("CursorHold", {
    group = group,
    callback = function() require("editor.buffers").on_idle() end,
})
vim.api.nvim_create_user_command("BufferTrim", function()
    local count = require("editor.buffers").trim(true)
    vim.notify(("Buffer list preserved · %d unloaded"):format(count))
end, { desc = "Unload inactive buffers, keeping modified, pinned, and debug buffers" })

-- Only change interactive shell terminals. Preserve debugger and task output.
vim.api.nvim_create_autocmd("TermOpen", {
    group = group,
    callback = function(ev)
        local cmd = vim.api.nvim_buf_get_name(ev.buf):match("//%d+:(.*)$")
        if cmd == vim.o.shell and vim.bo[ev.buf].scrollback == 10000 then vim.bo[ev.buf].scrollback = 3000 end
    end,
})
