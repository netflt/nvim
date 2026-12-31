local M = {}
local p = require("config.cpp_project")
local state = require("ide.state")
local function warn(message) vim.notify(message, vim.log.levels.WARN) end

-- Use the project's existing GDB scripts inside nvim-gdb. Each script starts
-- the inferior itself, so do not also request the default "start".
local modes = {
    entry = { "v5_entries" }, full = { "v5_entries", "v5_full" },
    stages = { "v5_stages" }, flow = { "v5_debug_case" },
    collect = { "v5_collect", "collect_step" }, snapshot = { "v5_snapshot", "snapshot_step" },
    walk = { "v5_after_snapshot", "walk_stop" }, cut = { "v5_partition_walk", "cut_step" },
}

local function launch(root, mode, saved)
    require("lazy").load({ plugins = { "nvim-gdb" } })
    local debugger = require("config.gdb")
    if saved then
        local target = saved.launch
        if not target then return warn("此记录仅有断点和观察项，请暂停后 :DebugRestore " .. mode) end
        if target.dir and p.profile(root).dir ~= target.dir then
            if vim.fn.filereadable(target.dir .. "/compile_commands.json") == 0 then
                return warn("保存的配置缺少编译数据库 · " .. target.dir)
            end
            p.select(target.dir, root, true)
        end
        debugger.debug(target.program, target.args, target.cwd)
        return
    end
    local stage = mode:match("^v5%-%l+$")
    local spec = modes[stage and "stages" or mode]
    if not spec then return warn("未知配置 · " .. mode) end
    local script = root .. "/examples/" .. spec[1] .. ".gdb"
    if vim.fn.filereadable(script) == 0 then return warn("找不到 " .. script) end
    if stage and not vim.tbl_contains(vim.fn.readfile(script), "define " .. stage) then return warn("未知流程") end
    local dir = root .. "/build/v5-debug-case"
    local prog = dir .. "/examples/v5_debug_case"
    local function build()
        if p.current() ~= root then return warn("工程已切换") end
        local ctx = require("config.cpp_tasks").context()
        if not ctx or ctx.dir ~= dir then return warn("请检查 V5 Debug 目录") end
        local options = { "-nx" }
        if spec[2] then vim.list_extend(options, { "-ex", "set $" .. spec[2] .. " = 1" }) end
        vim.list_extend(options, { "-x", script })
        if mode == "stages" or stage then vim.list_extend(options, { "-ex", "start" }) end
        if stage then vim.list_extend(options, { "-ex", stage }) end
        require("config.cpp_tasks").build(ctx, { name = "v5_debug_case", config = "Debug" }, function()
            debugger.debug(prog, { "main" }, root, nil, options)
        end)
    end
    require("ide.project").configure(root, dir, false, { "--preset", "dev", "-DCMAKE_BUILD_TYPE=Debug", "-DBUILD_TESTING=OFF" }, build)
end

local pending = setmetatable({}, { __mode = "k" })

-- The synchronous nvim-gdb wrapper runs a nested event loop for up to 500 ms.
-- Keep save/restore asynchronous and publish UI changes only in the initiating tab.
local function query(app, command, done)
    if pending[app] then return warn("正在处理断点，请稍后再试") end
    local tab = vim.api.nvim_get_current_tabpage()
    pending[app] = true
    coroutine.wrap(function()
        local ok, reply = pcall(app.custom_command_async, app, command)
        vim.schedule(function()
            pending[app] = nil
            if require("nvimgdb").apps[tab] ~= app then return end
            if not ok or not reply or reply == "" or reply == "[GDB busy]" then
                return warn("GDB 忙或未返回结果，请在暂停后重试")
            end
            if vim.api.nvim_get_current_tabpage() ~= tab then return warn("已切换标签页，请返回后重试") end
            done(reply)
        end)
    end)()
end

function M.command(cmd, o)
    local gdb = package.loaded.nvimgdb
    local app = gdb and gdb.apps[vim.api.nvim_get_current_tabpage()]
    local root = (app and vim.t.ide_root) or p.current()
    local profiles = state.read(root, "debug")
    local name = o.args ~= "" and o.args or "default"
    if cmd == "DebugForget" then
        profiles[name] = nil
        return state.write(root, "debug", profiles)
    end
    if cmd == "DebugProfile" then
        if app then return warn("请先结束当前调试") end
        if o.args ~= "" then return launch(root, name, profiles[name]) end
        local list = vim.tbl_keys(profiles)
        table.sort(list)
        if vim.fn.filereadable(root .. "/tools/v5-gdb") == 1 then
            vim.list_extend(list, { "entry", "full", "stages", "flow", "collect", "snapshot", "walk", "cut" })
        end
        if #list == 0 then return require("config.cpp_tasks").debug() end
        return vim.ui.select(list, { prompt = "调试配置" }, function(key)
            if key then launch(root, key, profiles[key]) end
        end)
    end
    if not app or not app:get_parser():is_paused() then return warn("请先暂停 GDB") end
    local debugger = require("config.gdb")
    if cmd == "DebugSave" then
        if modes[name] or name:match("^v5%-") then return warn("请使用其他名称，避免覆盖内置流程") end
        local saved = { watches = debugger.watches(), launch = vim.t.ide_launch }
        return query(app, "python _nvimgdb_points()", function(response)
            local ok, points = pcall(vim.json.decode, response)
            if not ok or type(points) ~= "table" then return warn("读取断点失败，请暂停后重试") end
            saved.points = points
            local latest = state.read(root, "debug")
            latest[name] = saved
            state.write(root, "debug", latest)
            vim.notify(("已保存 %s · %d 个断点"):format(name, #points))
        end)
    end
    local data = profiles[name]
    if not data then return warn("没有记录 · " .. name) end
    local encoded = vim.json.encode(vim.json.encode(data.points))
    query(app, "python _nvimgdb_restore(" .. encoded .. ")", function(reply)
        local added = reply:match("RESTORED%s+(%d+)")
        if not added then return warn(reply) end
        debugger.restore_watches(app, data.watches)
        vim.notify("已恢复观察项，新增断点 " .. added)
    end)
end

return M
