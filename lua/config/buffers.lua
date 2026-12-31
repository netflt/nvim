local M = {}
local api = vim.api
local pending = api.nvim_create_namespace("gdb-pending")
local last_check = -math.huge
local keep, age, batch = 32, 15 * 60, 3

local function can_unload(buf, pinned)
    if not api.nvim_buf_is_loaded(buf) then return false end
    local opts = vim.bo[buf]
    if not opts.buflisted or opts.buftype ~= "" or opts.bufhidden ~= "" or opts.modified then return false end
    if vim.b[buf].keep_loaded or buf == vim.fn.bufnr("#") or #vim.fn.win_findbuf(buf) > 0 then return false end
    local path = api.nvim_buf_get_name(buf)
    if path == "" or pinned:find("," .. path .. ",", 1, true) then return false end
    if vim.fn.filereadable(path) ~= 1 then return false end
    return #api.nvim_buf_get_extmarks(buf, pending, 0, -1, { limit = 1 }) == 0
end

-- Unload only. Keep listed buffers available for :buffer, the tabline and sessions.
function M.trim(manual)
    local gdb = package.loaded.nvimgdb
    if gdb and gdb.apps and next(gdb.apps) then return 0 end
    local files = {}
    for _, info in ipairs(vim.fn.getbufinfo({ bufloaded = 1 })) do
        if info.listed == 1 and info.name ~= "" and vim.bo[info.bufnr].buftype == "" then
            table.insert(files, info)
        end
    end
    if not manual and #files <= keep then return 0 end
    table.sort(files, function(a, b)
        if a.lastused == b.lastused then return a.bufnr < b.bufnr end
        return a.lastused < b.lastused
    end)
    local pins = vim.g.BufferlinePinnedBuffers
    -- Bufferline persists comma-separated paths. Paths themselves may contain commas.
    local pinned = type(pins) == "string" and ("," .. pins .. ",") or ""
    local cutoff = os.time() - age
    local count = 0
    for i = 1, manual and #files or (#files - keep) do
        local info = files[i]
        if not manual and (info.lastused > cutoff or count >= batch) then break end
        if (manual or info.lastused > 0) and can_unload(info.bufnr, pinned) then
            local ok = pcall(api.nvim_buf_delete, info.bufnr, { unload = true, force = false })
            if ok and not api.nvim_buf_is_loaded(info.bufnr) then count = count + 1 end
        end
    end
    return count
end

function M.on_idle()
    if vim.g.buffer_trim == false then return end
    local now = vim.uv.now()
    if now - last_check < 60000 then return end
    last_check = now
    M.trim(false)
end

return M
