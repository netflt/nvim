-- Pending extmarks follow edits until a launch succeeds. nvim-gdb owns live signs.
local api = vim.api
local session = require("ide.gdb.session")
local M = {}
local pending = api.nvim_create_namespace("gdb-pending")
local icons = { current = "", pending = "󰍷", breakpoint = "󰯰", conditional = "󰯳", log = "" }

function M.location(path, row) return ("break -source %q -line %d"):format(path, row) end

local breakpoint_signs = { conditional = "GdbConditionalBreakpoint", log = "GdbLogPoint" }

-- Keep nvim-gdb's IDs, count badges and cleanup. Only replace the glyph for a
-- single typed breakpoint, using the metadata in the same query response.
local function attach_breakpoint_signs(manager)
    if not manager or not manager.query_impl or not manager.query then return end
    local fetch, query = manager.query_impl, manager.query
    local kinds
    function manager.query_impl(...)
        local lines = fetch(...)
        kinds, lines._signs = lines._signs, nil
        return lines
    end
    function manager:query(buf, file)
        query(self, buf, file)
        if not kinds or not api.nvim_buf_is_valid(buf) then return end
        for _, sign in ipairs(vim.fn.sign_getplaced(buf, { group = "NvimGdb" })[1].signs) do
            local name = breakpoint_signs[kinds[tostring(sign.lnum)]]
            if name and sign.name == "GdbBreakpoint1" then
                vim.fn.sign_place(sign.id, sign.group, name, buf, { lnum = sign.lnum, priority = sign.priority })
            end
        end
    end
end

function M.setup_signs(group)
    local breakpoints = { icons.breakpoint }
    for _, suffix in ipairs({ "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹", "ⁿ" }) do
        breakpoints[#breakpoints + 1] = icons.breakpoint .. suffix
    end
    vim.g.nvimgdb_config_override = vim.tbl_extend("keep", vim.g.nvimgdb_config_override or {}, {
        sign_current_line = icons.current,
        sign_breakpoint = breakpoints,
        sign_breakpoint_priority = 90,
    })

    local function colors()
        local light = vim.o.background == "light"
        local function define(name, dark_fg, dark_index, light_fg, light_index)
            api.nvim_set_hl(0, name, {
                fg = light and light_fg or dark_fg,
                ctermfg = light and light_index or dark_index,
                bold = true,
            })
        end
        define("GdbCurrentLine", "#ffe45e", 221, "#805500", 94)
        define("GdbBreakpoint", "#ff9138", 208, "#b33c00", 130)
        define("GdbMultipleBreakpoints", "#ff79c6", 212, "#a31568", 125)
        define("GdbPendingBreakpoint", "#53dcff", 81, "#006480", 24)
        define("GdbLogPoint", "#9ece6a", 149, "#306000", 22)
    end
    colors()
    api.nvim_create_autocmd("ColorScheme", { group = group, callback = colors })

    vim.fn.sign_define("GdbConditionalBreakpoint", { text = icons.conditional, texthl = "GdbBreakpoint" })
    vim.fn.sign_define("GdbLogPoint", { text = icons.log, texthl = "GdbLogPoint" })
    -- nvim-gdb recreates the count-based signs when a session starts.
    api.nvim_create_autocmd("User", {
        group = group,
        pattern = "NvimGdbStart",
        callback = function()
            local app = package.loaded.nvimgdb and session.current()
            if
                app
                and app.breakpoint
                and app.breakpoint.query_impl == require("nvimgdb.backend.gdb").query_breakpoints
            then
                attach_breakpoint_signs(app.breakpoint)
            end
            for _, sign in ipairs(vim.fn.sign_getdefined()) do
                if sign.name == "GdbCurrentLine" then
                    vim.fn.sign_define(sign.name, { texthl = "GdbCurrentLine" })
                elseif sign.name:match("^GdbBreakpoint%d+$") then
                    local hl = sign.name == "GdbBreakpoint1" and "GdbBreakpoint" or "GdbMultipleBreakpoints"
                    vim.fn.sign_define(sign.name, { texthl = hl })
                end
            end
        end,
    })
end

-- Before the executable is loaded, let Neovim move the marks as the user edits.
function M.toggle()
    if session.current() then
        vim.cmd.GdbBreakpointToggle()
        return
    end
    if vim.bo.buftype ~= "" or api.nvim_buf_get_name(0) == "" then
        return session.notify("Open a named source file before setting a breakpoint.")
    end
    local line = api.nvim_win_get_cursor(0)[1] - 1
    local mark = api.nvim_buf_get_extmarks(0, pending, { line, 0 }, { line, -1 }, {})[1]
    if mark then
        api.nvim_buf_del_extmark(0, pending, mark[1])
    else
        api.nvim_buf_set_extmark(0, pending, line, 0, {
            sign_text = icons.pending,
            sign_hl_group = "GdbPendingBreakpoint",
            priority = 90,
        })
    end
end

function M.pending_in(dir)
    local marks = {}
    for _, buf in ipairs(api.nvim_list_bufs()) do
        local path = api.nvim_buf_get_name(buf)
        if api.nvim_buf_is_loaded(buf) and vim.startswith(path, dir .. "/") then
            for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, pending, 0, -1, {})) do
                table.insert(marks, { buf = buf, id = mark[1], cmd = M.location(path, mark[2] + 1) })
            end
        end
    end
    return marks
end

function M.remove(marks)
    for _, mark in ipairs(marks) do
        api.nvim_buf_del_extmark(mark.buf, pending, mark.id)
    end
end

return M
