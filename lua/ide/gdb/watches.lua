local api = vim.api
local session = require("ide.gdb.session")
local M = {}

-- GdbCreateWatch queries even as the inferior resumes. Only evaluate in
-- a stopped frame, after nvim-gdb finishes handling the new location.
local panels = {}
local variables = require("ide.gdb.variables")
local refresh_delay_ms = 32

local function cancel_refresh(panel)
    panel.version = panel.version + 1
    panel.ready, panel.deferred = false, nil
    if panel.timer then
        panel.timer:close()
        panel.timer = nil
    end
end

-- One outstanding request per panel. A newer stop supersedes the entire
-- batch, including any remaining watches, without waiting on the UI thread.
local function update(panel, item)
    if panel.busy or panels[panel.tab] ~= panel or session.current() ~= panel.app then return end
    if not api.nvim_win_is_valid(panel.win) or api.nvim_win_get_buf(panel.win) ~= panel.buf then return end
    if panel.deferred then
        local batch = panel.deferred
        panel.deferred = nil
        if batch.item then
            variables.expand(panel, batch.item, batch.results[1].value)
        else
            variables.render(panel, batch.results)
            panel.snapshot = panel.version
        end
        return
    end
    local parser = panel.app:get_parser()
    if not parser:is_paused() or not parser:is_still() then return end
    if item then
        if panel.snapshot ~= panel.version or panel.ready then return end
    elseif not panel.ready then
        return
    end
    panel.ready, panel.busy = false, true
    local version = panel.version
    coroutine.wrap(function()
        local results = {}
        local commands = item and { item.pointer } or panel.commands
        for i, command in ipairs(commands) do
            local action
            if panel.app.backend.cpp_variables then action = item and "deref" or (i == 1 and "reset" or "read") end
            local ok, value = pcall(panel.app.custom_command_async, panel.app, variables.query(command, action))
            if panel.version ~= version or panels[panel.tab] ~= panel then break end
            -- A new 'next' can reach GDB before NvimGdbBreak fires. Discard
            -- this whole batch and wait for the parser's next NvimGdbQuery.
            if value == session.busy_reply or not parser:is_still() then
                panel.busy, panel.ready = false, true
                return
            end
            if not ok or value == nil then
                value = "Query failed"
            elseif value == "" then
                value = "Query timed out or exceeded the size limit. Narrow the watch expression."
            end
            results[#results + 1] = { command = command, value = value }
        end
        panel.busy = false
        if panels[panel.tab] ~= panel then return end
        if panel.version == version then panel.deferred = { item = item, results = results } end
        -- If the tab was hidden, TabEnter will publish the completed batch.
        update(panel)
    end)()
end

local function refresh(panel)
    cancel_refresh(panel)
    variables.status(panel, panel.items and "Updating · Previous values" or "Reading…")
    local version = panel.version
    panel.timer = vim.defer_fn(function()
        if panel.version ~= version then return end
        panel.timer, panel.ready = nil, true
        update(panel)
    end, refresh_delay_ms)
end

function M.toggle(app, command)
    local tab = api.nvim_get_current_tabpage()
    local panel = panels[tab]
    if not panel or not api.nvim_win_is_valid(panel.win) then
        local buf = api.nvim_create_buf(false, true)
        local win = variables.open(buf, app:get_win().jump_win, app.client.win)
        panel = { tab = tab, buf = buf, win = win, app = app, commands = {}, version = 0 }
        panel.expand = function(item) update(panel, item) end
        panels[tab] = panel
        vim.bo[buf].bufhidden = "wipe"
        vim.bo[buf].modifiable = false
        variables.setup(panel)
        vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf })
        api.nvim_create_autocmd("BufWipeout", {
            buffer = buf,
            once = true,
            callback = function()
                cancel_refresh(panel)
                if panels[tab] == panel then panels[tab] = nil end
            end,
        })
    end
    local index = vim.fn.index(panel.commands, command)
    if index >= 0 then
        table.remove(panel.commands, index + 1)
    else
        table.insert(panel.commands, 1, command)
        if command ~= "info locals" then api.nvim_win_set_cursor(panel.win, { 1, 0 }) end
    end
    if #panel.commands == 0 then
        api.nvim_win_close(panel.win, true)
    else
        refresh(panel)
    end
end

function M.watches()
    local panel = panels[api.nvim_get_current_tabpage()]
    return panel and vim.deepcopy(panel.commands) or {}
end

function M.restore_watches(app, commands)
    local current = M.watches()
    for i = #commands, 1, -1 do
        if not vim.tbl_contains(current, commands[i]) then M.toggle(app, commands[i]) end
    end
end

function M.handle_event(tab, event)
    local panel = panels[tab]
    if not panel then return end
    if event == "NvimGdbBreak" then return refresh(panel) end
    cancel_refresh(panel)
    if event == "NvimGdbCleanup" then
        panels[tab] = nil
        if api.nvim_win_is_valid(panel.win) then api.nvim_win_close(panel.win, true) end
    else
        variables.status(panel, "Running · Previous values")
    end
end

function M.setup(group)
    -- GDB may still be fetching breakpoints when the refresh timer expires.
    -- Its parser becomes paused just after the NvimGdbQuery callback returns.
    local function resume_refresh()
        local panel = panels[api.nvim_get_current_tabpage()]
        if panel and (panel.ready or panel.deferred) then vim.schedule(function() update(panel) end) end
    end
    api.nvim_create_autocmd("TabEnter", { group = group, callback = resume_refresh })
    api.nvim_create_autocmd("User", { group = group, pattern = "NvimGdbQuery", callback = resume_refresh })
end

return M
