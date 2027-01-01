-- Save, restore and launch a project's debugger profiles.
local session = require("ide.gdb.session")
local M = {}
local p = require("ide.project.workspace")
local state = require("ide.state")
local function warn(message) vim.notify(message, vim.log.levels.WARN) end

local function launch(root, name, saved)
    if not saved then return warn("No saved debug profile found · " .. name) end
    local target = saved.launch
    if not target then
        return warn("Only breakpoints and watches were saved. Pause GDB and run :DebugRestore " .. name)
    end
    if target.dir then
        if not require("ide.project.cmake").owns(root, target.dir) then
            return warn("The saved build no longer belongs to this project · " .. target.dir)
        end
        if p.profile(root).dir ~= target.dir and not p.select_profile(root, target.dir) then return end
    end
    require("lazy").load({ plugins = { "nvim-gdb" } })
    require("ide.gdb").debug(target.program, target.args, target.cwd)
end

local pending = setmetatable({}, { __mode = "k" })

-- The synchronous nvim-gdb wrapper runs a nested event loop for up to 500 ms.
-- Keep save/restore asynchronous and publish UI changes only in the initiating tab.
local function query(app, command, done)
    if pending[app] then return warn("A breakpoint request is in progress. Try again shortly.") end
    local tab = vim.api.nvim_get_current_tabpage()
    pending[app] = true
    coroutine.wrap(function()
        local ok, reply = pcall(app.custom_command_async, app, command)
        vim.schedule(function()
            pending[app] = nil
            if require("nvimgdb").apps[tab] ~= app then return end
            if not ok or not reply or reply == "" or reply == session.busy_reply then
                return warn("GDB is busy or did not respond. Retry when the program stops.")
            end
            if vim.api.nvim_get_current_tabpage() ~= tab then
                return warn("Return to the original tab and try again.")
            end
            done(reply)
        end)
    end)()
end

function M.command(cmd, o)
    local gdb = package.loaded.nvimgdb
    local app = gdb and gdb.apps[vim.api.nvim_get_current_tabpage()]
    local root = (app and app.ide_root) or p.current()
    local profiles = state.read(root, "debug")
    local name = o.args ~= "" and o.args or "default"
    if cmd == "DebugForget" then
        profiles[name] = nil
        return state.write(root, "debug", profiles)
    end
    if cmd == "DebugProfile" then
        if app then return warn("Stop the current debug session first.") end
        if o.args ~= "" then return launch(root, name, profiles[name]) end
        local list = vim.tbl_keys(profiles)
        table.sort(list)
        if #list == 0 then return require("ide.project.build").debug() end
        return vim.ui.select(list, { prompt = "Select a debug profile" }, function(key)
            if not key then return end
            if p.current() ~= root then return warn("The active project changed.") end
            launch(root, key, profiles[key])
        end)
    end
    if not app or not app:get_parser():is_paused() then return warn("Pause the program in GDB first.") end
    local debugger = require("ide.gdb")
    if cmd == "DebugSave" then
        local saved = { watches = debugger.watches(), launch = app.ide_launch }
        return query(app, "python _nvimgdb_points()", function(response)
            local ok, points = pcall(vim.json.decode, response)
            if not ok or type(points) ~= "table" then
                return warn("Could not read breakpoints. Pause the program and retry.")
            end
            saved.points = points
            local latest = state.read(root, "debug")
            latest[name] = saved
            state.write(root, "debug", latest)
            vim.notify(("Saved %s · %d %s"):format(name, #points, #points == 1 and "breakpoint" or "breakpoints"))
        end)
    end
    local data = profiles[name]
    if not data then return warn("No saved debug profile found · " .. name) end
    local encoded = vim.json.encode(vim.json.encode(data.points))
    query(app, "python _nvimgdb_restore(" .. encoded .. ")", function(reply)
        local added = reply:match("RESTORED%s+(%d+)")
        if not added then return warn(reply) end
        debugger.restore_watches(app, data.watches)
        vim.notify("Watches restored · " .. added .. (added == "1" and " new breakpoint" or " new breakpoints"))
    end)
end

return M
