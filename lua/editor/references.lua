-- Keep reference jumps, but never enumerate all the buffer's extmarks on a cursor move.
local api = vim.api
local group = api.nvim_create_augroup("IdleReferences", { clear = true })
local method = "textDocument/documentHighlight"

local function highlight(event)
    local buf = event.buf
    local win = api.nvim_get_current_win()
    local client = vim.lsp.get_clients({ bufnr = buf, method = method })[1]
    vim.lsp.util.buf_clear_references(buf)
    if not client or vim.b[buf].snacks_words == false or vim.g.snacks_words == false then return end
    local pos, tick = api.nvim_win_get_cursor(win), api.nvim_buf_get_changedtick(buf)
    if client.name == "clangd" and not api.nvim_get_current_line():sub(pos[2] + 1, pos[2] + 1):match("[%w_]") then
        return
    end
    local params = vim.lsp.util.make_position_params(win, client.offset_encoding)
    client:request(method, params, function(err, refs)
        if err or not refs or #refs == 0 then return end
        if
            api.nvim_get_current_win() ~= win
            or api.nvim_get_current_buf() ~= buf
            or vim.fn.mode() ~= "n"
            or api.nvim_buf_get_changedtick(buf) ~= tick
            or not vim.deep_equal(pos, api.nvim_win_get_cursor(win))
        then
            return
        end
        vim.lsp.util.buf_highlight_references(buf, refs, client.offset_encoding)
    end, buf)
end

local function attach(event)
    local buf = event.buf
    local client = vim.lsp.get_client_by_id(event.data.client_id)
    if not client or not client:supports_method(method, buf) then return end
    api.nvim_clear_autocmds({ group = group, buffer = buf })
    api.nvim_create_autocmd("CursorHold", { group = group, buffer = buf, callback = highlight })
    api.nvim_create_autocmd({ "InsertEnter", "BufLeave", "LspDetach" }, {
        group = group,
        buffer = buf,
        callback = function() vim.lsp.util.buf_clear_references(buf) end,
    })
    -- Retain the highlights between jumps until the next pause.
    for key, direction in pairs({ ["]]"] = 1, ["[["] = -1, ["<M-n>"] = 1, ["<M-p>"] = -1 }) do
        vim.keymap.set(
            "n",
            key,
            function() Snacks.words.jump(direction * vim.v.count1, key:sub(1, 1) == "<") end,
            { buffer = buf, desc = direction == 1 and "Next reference" or "Previous reference" }
        )
    end
end

return { attach = attach }
