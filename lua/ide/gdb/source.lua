-- Only the focused debugger source window receives temporary key bindings.
local api = vim.api
local session = require("ide.gdb.session")
local M = {}

-- A split source window can cost a full repaint on each wheel tick over SSH.
-- Observe the wheel without replacing native scrolling or replaying input.
function M.setup_scroll(group)
    local ns = api.nvim_create_namespace("gdb-source-wheel")
    local up, down = vim.keycode("<ScrollWheelUp>"), vim.keycode("<ScrollWheelDown>")
    local burst_ms, idle_ms = 55, 130
    local last, count, active = 0, 0, nil
    -- An empty local listchars inherits the global dots. A blank trailing space
    -- hides just the dots while keeping the same tab widths and line wrapping.
    local quiet = "trail: "

    local function restore()
        local state = active
        active, count = nil, 0
        if not state then return end
        state.timer:close()
        local buf = state.buf
        if not api.nvim_buf_is_valid(buf) then return end
        if vim.b[buf].snacks_indent == false then vim.b[buf].snacks_indent = state.indent end
        -- A new split copies local options before WinLeave runs.
        for _, win in ipairs(vim.fn.win_findbuf(buf)) do
            if state.chars and vim.wo[win][0].listchars == quiet then
                vim.wo[win][0].listchars = state.chars
            elseif _G.Snacks then
                Snacks.util.redraw(win)
            end
        end
    end

    local idle = vim.schedule_wrap(function()
        if active and not active.timer:is_active() then restore() end
    end)
    local function wheel(key)
        if key ~= up and key ~= down then
            if count > 0 then restore() end
            return
        end
        local app = session.current()
        local win = app and app:get_win().jump_win
        if
            not win
            or vim.g.gdb_fast_scroll == false
            or vim.fn.getmousepos().winid ~= win
            or api.nvim_win_get_width(win) == vim.o.columns
        then
            if count > 0 then restore() end
            return
        end
        local now = vim.uv.now()
        count, last = now - last < burst_ms and count + 1 or 1, now
        if not active then
            if count < 3 then return end
            local buf = api.nvim_win_get_buf(win)
            if vim.bo[buf].buftype ~= "" or vim.bo[buf].filetype == "bigfile" then return end
            -- Snacks controls guides per buffer. Keep other views of that file unchanged.
            if #vim.fn.win_findbuf(buf) > 1 then return end
            local dots = vim.wo[win].list and vim.wo[win].listchars == "space:·"
            if not dots and vim.b[buf].snacks_indent == false then return end
            active = { buf = buf, indent = vim.b[buf].snacks_indent, timer = assert(vim.uv.new_timer()) }
            vim.b[buf].snacks_indent = false
            if dots then
                active.chars = vim.wo[win][0].listchars
                vim.wo[win][0].listchars = quiet
            end
        end
        active.timer:start(idle_ms, 0, idle)
    end

    api.nvim_create_autocmd({ "BufLeave", "WinLeave", "BufWinLeave" }, { group = group, callback = restore })
    api.nvim_create_autocmd("User", {
        group = group,
        pattern = { "NvimGdbStart", "NvimGdbCleanup" },
        callback = function()
            restore()
            vim.on_key(next(require("nvimgdb").apps) and wheel or nil, ns)
        end,
    })
end

function M.focus(app)
    local win = app:get_win().jump_win
    if win and api.nvim_win_is_valid(win) then
        vim.cmd.stopinsert()
        api.nvim_set_current_win(win)
    end
end

function M.switch(app)
    local win = app.client.win
    if api.nvim_get_current_win() == win then
        M.focus(app)
    elseif win and api.nvim_win_is_valid(win) then
        api.nvim_set_current_win(win)
        vim.cmd.startinsert()
    end
end

-- Save buffer-local mappings so leaving single-key mode restores the editor.
local shortcuts = {
    n = { "GdbNext", "Step over" },
    s = { "GdbStep", "Step into" },
    c = { "GdbContinue", "Continue execution" },
    f = { "GdbFinish", "Finish the current function" },
    b = { "GdbBreakpointToggle", "Toggle breakpoint" },
    p = { "GdbEvalWord", "Print the variable under the cursor" },
    U = { "GdbFrameUp", "Move up one stack frame" },
    D = { "GdbFrameDown", "Move down one stack frame" },
}
local hint =
    "%#DiagnosticWarn# GDB %#WinBar#  n next   s step   c continue   f finish   u until line   b breakpoint   p print   U/D frame  %= Esc edit  "
local bound

local function unbind()
    if not bound then return end
    local old = bound
    bound = nil
    -- A new split copies the source window's winbar before WinLeave.
    for _, win in ipairs(api.nvim_list_wins()) do
        if vim.wo[win].winbar == hint then vim.wo[win].winbar = old.bar end
    end
    if not api.nvim_buf_is_loaded(old.buf) then return end
    api.nvim_buf_call(old.buf, function()
        for _, key in ipairs(old.keys) do
            local current = vim.fn.maparg(key.lhs, key.mode, false, true)
            if current.buffer == 1 and current.desc == key.desc then
                vim.keymap.del(key.mode, key.lhs, { buffer = old.buf })
                if key.saved.buffer == 1 then vim.fn.mapset(key.mode, false, key.saved) end
            end
        end
    end)
end

function M.leave()
    vim.t.gdb_single_keys = nil
    unbind()
end

function M.bind()
    if not vim.t.gdb_single_keys or vim.bo.buftype ~= "" then return end
    local app = session.current()
    local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
    if not app or app:get_win().jump_win ~= win then return end
    if bound and bound.win == win and bound.buf == buf then return end
    unbind()
    bound = { win = win, buf = buf, bar = vim.wo.winbar, keys = {} }
    local function bind(mode, lhs, action, name, silent)
        local desc = "GDB · " .. name
        table.insert(bound.keys, {
            mode = mode,
            lhs = lhs,
            desc = desc,
            saved = vim.fn.maparg(lhs, mode, false, true),
        })
        vim.keymap.set(mode, lhs, action, { buffer = buf, silent = silent ~= false, nowait = true, desc = desc })
    end
    for lhs, shortcut in pairs(shortcuts) do
        bind("n", lhs, "<cmd>" .. shortcut[1] .. "<CR>", shortcut[2])
    end
    bind("n", "u", ":Gdb until ", "Run until the specified line", false)
    bind("x", "p", ":GdbEvalRange<CR>", "Print the selected expression")
    bind("n", "<Esc>", M.leave, "Return to normal editing")
    vim.wo.winbar = hint
end

function M.setup(group)
    M.setup_scroll(group)
    api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, { group = group, callback = unbind })
    api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, { group = group, callback = M.bind })
end

return M
