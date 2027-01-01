-- Snacks v2.22 sends the first SSH image in a burst. Queue the packets through
-- Neovim when stderr is a terminal so a full nonblocking PTY cannot drop data.
local terminal = package.loaded["snacks.image.terminal"]
if not terminal or not terminal.env().remote then return end

if vim.uv.guess_handle(vim.v.stderr) == "tty" then
    terminal.write = function(data) vim.api.nvim_chan_send(vim.v.stderr, data) end
end

-- Some SSH clients pass rows and columns without pixel dimensions.
local function ensure_cell_size()
    local size = terminal.size()
    if size.cell_width > 0 and size.cell_height > 0 then return end
    size.cell_width, size.cell_height = 9, 18
    size.width, size.height = size.columns * 9, size.rows * 18
end

ensure_cell_size()
vim.api.nvim_create_autocmd("VimResized", {
    group = vim.api.nvim_create_augroup("ide_image_size", { clear = true }),
    callback = ensure_cell_size,
})
