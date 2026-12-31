-- LazyVim's resize hook visits every tab and equalizes even manually sized
-- panes. Let Neovim resize the visible layout. Ctrl-W = stays available.
if vim.fn.exists("#lazyvim_resize_splits#VimResized") == 1 then
    vim.api.nvim_clear_autocmds({ group = "lazyvim_resize_splits", event = "VimResized" })
end

local group = vim.api.nvim_create_augroup("global_performance", { clear = true })
vim.api.nvim_create_autocmd("CursorHold", {
    group = group,
    callback = function() require("config.buffers").on_idle() end,
})
vim.api.nvim_create_user_command("BufferTrim", function()
    local count = require("config.buffers").trim(true)
    vim.notify(("已卸载 %d 个缓冲区，保留文件列表"):format(count))
end, { desc = "卸载未使用的隐藏文件，跳过修改、固定和调试中的文件" })

-- Only change interactive shell terminals. Preserve debugger and task output.
vim.api.nvim_create_autocmd("TermOpen", {
    group = group,
    callback = function(ev)
        local cmd = vim.api.nvim_buf_get_name(ev.buf):match("//%d+:(.*)$")
        if cmd == vim.o.shell and vim.bo[ev.buf].scrollback == 10000 then
            vim.bo[ev.buf].scrollback = 3000
        end
    end,
})
