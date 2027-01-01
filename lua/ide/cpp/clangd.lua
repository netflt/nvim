-- Manage only clangd clients started by this configuration.
local M = {}
local api, lsp = vim.api, vim.lsp
local idle, failures, restarting = {}, {}, {}
local delays = { 1000, 3000, 10000 }
local leaving = false
api.nvim_create_autocmd("VimLeavePre", {
    callback = function() leaving = true end,
})

local function cancel_idle(id)
    local timer = idle[id]
    if timer and not timer:is_closing() then timer:close() end
    idle[id] = nil
end

-- clangd may finish parsing an older edit while newer changes are still
-- queued locally. Keep the last confirmed diagnostics until the next report.
function M.publish_diagnostics(err, result, ctx, ...)
    if result and type(result.version) == "number" then
        local buf = vim.fn.bufnr(vim.uri_to_fname(result.uri))
        local current = lsp.util.buf_versions and lsp.util.buf_versions[buf]
        if current and result.version < current then return end
    end
    return lsp.handlers["textDocument/publishDiagnostics"](err, result, ctx, ...)
end

api.nvim_create_autocmd("LspAttach", {
    callback = function(e)
        local id = e.data.client_id
        cancel_idle(id)
        local client = lsp.get_client_by_id(id)
        if not client or not client.config.ide_clangd then return end
        local ns = lsp.diagnostic.get_namespace(id)
        if not vim.diagnostic.config(nil, ns).update_in_insert then
            vim.diagnostic.config({ update_in_insert = true }, ns)
        end
        -- A semantic token request prompts clangd to parse the latest edit.
        -- Neovim 0.11 starts the highlighter after LspAttach and start() can
        -- only raise its debounce. Reuse its timer if the internal layout
        -- matches, leaving shared highlighters and other versions alone.
        if vim.fn.has("nvim-0.12") == 0 then
            vim.defer_fn(function()
                local st = vim.tbl_get(lsp.semantic_tokens, "__STHighlighter", "active", e.buf)
                local clients = st and st.client_state
                if clients and clients[id] and st.debounce == 200 and vim.tbl_count(clients) == 1 then
                    st.debounce = 140
                end
            end, 20)
        end
    end,
})
api.nvim_create_autocmd("LspDetach", {
    callback = function(e)
        local id = e.data.client_id
        -- Neovim removes the buffer from attached_buffers after LspDetach.
        vim.schedule(function()
            local client = lsp.get_client_by_id(id)
            if
                leaving
                or not client
                or not client.config.ide_clangd
                or client:is_stopped()
                or next(client.attached_buffers)
                or idle[id]
            then
                return
            end
            local delay = tonumber(vim.g.clangd_idle_ms) or 180000
            if delay <= 0 then return end
            idle[id] = vim.defer_fn(function()
                idle[id] = nil
                if not leaving and lsp.get_client_by_id(id) == client and not next(client.attached_buffers) then
                    client:stop()
                end
            end, delay)
        end)
    end,
})

local function attach(root, buffers)
    if leaving or not lsp.is_enabled("clangd") or vim.fn.executable("clangd") == 0 then return end
    local project = require("ide.project.workspace")
    for _, buf in ipairs(buffers) do
        if
            api.nvim_buf_is_loaded(buf)
            and vim.bo[buf].buftype == ""
            and vim.tbl_contains(lsp.config.clangd.filetypes, vim.bo[buf].filetype)
            and project.language_root(buf) == root
            and not next(lsp.get_clients({ name = "clangd", bufnr = buf, _uninitialized = true }))
        then
            local config = vim.deepcopy(lsp.config.clangd)
            config.root_dir = root
            lsp.start(config, { bufnr = buf })
        end
    end
end

function M.on_exit(code, signal, id)
    local client = lsp.get_client_by_id(id)
    -- In 0.11 is_stopped() also returns true for a crashed transport.
    -- _is_stopping is set only when Neovim explicitly requests shutdown.
    if not client or client._is_stopping or (code == 0 and signal == 0) then
        vim.schedule(function() cancel_idle(id) end)
        return
    end
    local root, buffers = client.root_dir, vim.tbl_keys(client.attached_buffers)
    vim.schedule(function()
        cancel_idle(id)
        if leaving or not root or #buffers == 0 or restarting[root] or not lsp.is_enabled("clangd") then return end
        local now = vim.uv.now()
        local prev = failures[root]
        local attempt = prev and now - prev.time < 60000 and prev.attempt + 1 or 1
        local record = { attempt = attempt, time = now }
        failures[root] = record
        if not delays[attempt] then
            return vim.notify(
                "clangd repeatedly exited. Check :LspLog and retry with :CppRestart.",
                vim.log.levels.WARN
            )
        end
        vim.defer_fn(function()
            if failures[root] == record then attach(root, buffers) end
        end, delays[attempt])
    end)
end

-- CMake can replace compile_commands.json with identical bytes. Store a small
-- fingerprint, never the full database. Large files fall back to metadata so
-- opening a very large project cannot block on reading its compilation database.
function M.revision(dir)
    if not dir then return end
    local path = vim.uv.fs_realpath(dir .. "/compile_commands.json") or vim.uv.fs_realpath(dir .. "/compile_flags.txt")
    local stat = path and vim.uv.fs_stat(path)
    if not stat or stat.type ~= "file" then return end
    if stat.size > 512 * 1024 then return { path = path, stat = stat } end
    local fd = vim.uv.fs_open(path, "r", 0)
    if not fd then return end
    local bytes = vim.uv.fs_read(fd, stat.size, 0)
    vim.uv.fs_close(fd)
    if not bytes or #bytes ~= stat.size or bytes:find("%z") then return end
    return { path = path, digest = vim.fn.sha256(bytes) }
end

local function unchanged(previous, dir)
    local current = M.revision(dir)
    if not previous or not current or previous.path ~= current.path then return false end
    if current.digest then return previous.digest == current.digest end
    return require("ide.cache").same_file(previous.stat, current.stat)
end

function M.sync(root, db, refresh)
    local found = false
    for _, client in ipairs(lsp.get_clients({ name = "clangd", _uninitialized = true })) do
        if client.root_dir == root and client.config.ide_clangd then
            found = true
            if client.config.ide_database ~= db or (refresh and not unchanged(client.config.ide_revision, db)) then
                return M.restart(root)
            end
        end
    end
    if refresh and not found then M.restart(root) end
end

function M.restart(root)
    if not lsp.is_enabled("clangd") or restarting[root] then return end
    if vim.fn.executable("clangd") == 0 then
        return vim.notify("clangd is unavailable. Check :IDEHealth.", vim.log.levels.WARN)
    end
    failures[root] = nil
    local ids = {}
    for _, client in ipairs(lsp.get_clients({ name = "clangd", _uninitialized = true })) do
        if client.root_dir == root and client.config.ide_clangd then
            ids[#ids + 1] = client.id
            client:stop()
        end
    end
    restarting[root] = true
    local deadline = vim.uv.now() + 5000
    local function restart()
        if leaving then return end
        for _, id in ipairs(ids) do
            if lsp.get_client_by_id(id) then
                if vim.uv.now() < deadline then return vim.defer_fn(restart, 100) end
                restarting[root] = nil
                return vim.notify("clangd did not stop in time. Retry with :CppRestart.", vim.log.levels.WARN)
            end
        end
        restarting[root] = nil
        attach(root, api.nvim_list_bufs())
    end
    restart()
end

return M
