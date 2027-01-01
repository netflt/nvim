-- On-demand Sixel preview for Windows Terminal over SSH.
local M = {}
local api = vim.api
local formats = { svg = true, png = true, jpg = true, jpeg = true, webp = true }

local function warn(message) vim.notify(message, vim.log.levels.WARN, { title = "Image preview" }) end

local function layout()
    return {
        relative = "editor",
        row = 1,
        col = 1,
        width = math.max(1, vim.o.columns - 4),
        height = math.max(1, vim.o.lines - vim.o.cmdheight - 4),
    }
end

function M.command(_, opts)
    local path = opts.args
    if path == "" or path == "%" then path = api.nvim_buf_get_name(0) end
    path = vim.fn.fnamemodify(path:gsub("\\ ", " "), ":p")
    if not formats[vim.fn.fnamemodify(path, ":e"):lower()] or vim.fn.filereadable(path) ~= 1 then
        return warn("Open a saved SVG, PNG, JPEG or WebP file, or use :ImagePreview path/to/file.svg")
    end
    if #api.nvim_list_uis() == 0 or vim.uv.guess_handle(vim.v.stderr) ~= "tty" then
        return warn("A Sixel terminal such as Windows Terminal 1.22 or later is required.")
    end
    if vim.fn.executable("chafa") == 0 then return warn("Install Chafa 1.14 or later to preview images.") end

    local parent, source, view = api.nvim_get_current_win(), api.nvim_get_current_buf(), vim.fn.winsaveview()
    local tick = api.nvim_buf_get_changedtick(source)
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].modifiable = false
    local win = api.nvim_open_win(
        buf,
        true,
        vim.tbl_extend("force", layout(), {
            style = "minimal",
            border = "rounded",
            title = " " .. vim.fn.strtrans(vim.fn.fnamemodify(path, ":t")) .. " ",
            footer = " Sixel   r Refresh   q Close ",
        })
    )
    vim.wo[win].winblend = 0

    local job, generation = nil, 0
    local function cancel()
        generation = generation + 1
        if job and not job:is_closing() then job:kill(15) end
        job = nil
    end

    local function refresh()
        cancel()
        local id = generation
        local function active()
            return id == generation and api.nvim_get_current_win() == win and api.nvim_get_current_buf() == buf
        end
        local cfg = layout()
        api.nvim_win_set_config(win, cfg)
        vim.cmd("redraw!")
        -- Windows Terminal uses 10x20 Sixel pixels per cell, even with zero
        -- SSH pixel dimensions. Chafa uses 8x8 units on pipes with ratio 1.
        local w = math.min(240, math.floor((cfg.width - 2) * 10 / 8))
        local h = math.min(180, math.floor((cfg.height - 2) * 20 / 8))
        if w < 2 or h < 2 then return end
        local size = ("%dx%d"):format(w, h)
        local args = {
            "chafa",
            "--format=sixels",
            "--font-ratio=1",
            "--scale=max",
            "--size=" .. size,
            "--view-size=" .. size,
            "--align=left,top",
            "--animate=off",
            "--threads=2",
            "--polite=on",
            "--passthrough=none",
            "--",
            path,
        }
        job = vim.system(
            args,
            { timeout = 8000 },
            vim.schedule_wrap(function(result)
                if not active() then return end
                job = nil
                local data = result.stdout or ""
                local width, height = data:match('^\27P[%d;]*q"1;1;(%d+);(%d+)')
                if result.code ~= 0 or not width or not data:match("^\27P[ -~]+\27\\$") then
                    api.nvim_win_close(win, true)
                    return warn("Chafa could not render this file. Check the image format and SVG support.")
                end
                local row = 3 + math.max(0, math.floor((cfg.height - tonumber(height) / 20) / 2))
                local col = 3 + math.max(0, math.floor((cfg.width - tonumber(width) / 10) / 2))
                -- Queue the complete frame after the floating window has been drawn.
                local frame = ("\0277\27[%d;%dH"):format(row, col) .. data .. "\0278"
                api.nvim_chan_send(vim.v.stderr, frame)
            end)
        )
    end

    local function close()
        if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf then api.nvim_win_close(win, true) end
    end
    for _, key in ipairs({ "q", "<Esc>" }) do
        vim.keymap.set("n", key, close, { buffer = buf, desc = "Close image preview" })
    end
    vim.keymap.set("n", "r", refresh, { buffer = buf, desc = "Refresh image" })
    local resized = false
    api.nvim_create_autocmd("VimResized", {
        buffer = buf,
        callback = function()
            resized = true
            cancel()
            local id = generation
            vim.defer_fn(function()
                if id == generation and api.nvim_get_current_win() == win then refresh() end
            end, 100)
        end,
    })
    api.nvim_create_autocmd("WinLeave", { buffer = buf, callback = vim.schedule_wrap(close) })
    api.nvim_create_autocmd("BufWipeout", {
        buffer = buf,
        once = true,
        callback = function()
            cancel()
            vim.schedule(function()
                -- Shrinking a split behind a float can move its cursor on re-entry.
                if
                    resized
                    and api.nvim_get_current_win() == parent
                    and api.nvim_get_current_buf() == source
                    and api.nvim_buf_get_changedtick(source) == tick
                then
                    vim.fn.winrestview(view)
                end
                vim.cmd("redraw!")
            end)
        end,
    })
    refresh()
end

return M
