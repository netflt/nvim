-- nvim-gdb owns the source/terminal F4–F12 mappings while a session is active.
local M = {}
local api = vim.api
local pending = api.nvim_create_namespace("gdb-pending")
local previous = {}

local function notify(text)
    vim.notify(text, vim.log.levels.WARN, { title = "GDB" })
end

local function session()
    return require("nvimgdb").apps[api.nvim_get_current_tabpage()]
end

local function root()
    local cwd = vim.fn.getcwd()
    return vim.fs.root(cwd, ".git") or cwd
end

local function location(path, row)
    return ("break -source %q -line %d"):format(path, row)
end

-- Before the executable is loaded, let Neovim move the marks as the user edits.
local function toggle()
    if session() then
        vim.cmd.GdbBreakpointToggle()
        return
    end
    if vim.bo.buftype ~= "" or api.nvim_buf_get_name(0) == "" then
        return notify("请在已命名的源码文件中设置断点")
    end
    local line = api.nvim_win_get_cursor(0)[1] - 1
    local mark = api.nvim_buf_get_extmarks(0, pending, { line, 0 }, { line, -1 }, {})[1]
    if mark then
        api.nvim_buf_del_extmark(0, pending, mark[1])
    else
        api.nvim_buf_set_extmark(0, pending, line, 0, {
            sign_text = "●", sign_hl_group = "DiagnosticWarn", priority = 90,
        })
    end
end

local function pending_in(dir)
    local marks = {}
    for _, buf in ipairs(api.nvim_list_bufs()) do
        local path = api.nvim_buf_get_name(buf)
        if api.nvim_buf_is_loaded(buf) and vim.startswith(path, dir .. "/") then
            for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, pending, 0, -1, {})) do
                table.insert(marks, { buf = buf, id = mark[1], cmd = location(path, mark[2] + 1) })
            end
        end
    end
    return marks
end

-- Keep targets in memory, separately for each working directory.
local function edit_target(single)
    local last = previous[vim.fn.getcwd()]
    api.nvim_feedkeys((single and ":GdbLaunch! " or ":GdbLaunch ") .. (last and last.raw or ""), "n", false)
end

local function launch(args, raw, single, workdir, stop, script)
    if session() then return notify("先按 <leader>de 结束当前会话") end
    if not args or #args == 0 then return edit_target(single) end
    if vim.fn.executable("gdb") == 0 then return notify("找不到 gdb") end

    local cwd = workdir or vim.fn.getcwd()
    local file = vim.fn.fnamemodify(vim.fs.normalize(args[1]), ":p")
    if vim.fn.executable(file) == 0 then file = vim.fn.exepath(args[1]) end
    if file == "" then return notify("找不到可执行文件 " .. args[1]) end

    local marks = pending_in(workdir or root())
    local cmd = { "gdb", "-q", "--cd=" .. cwd, "-ex", "set pagination off" }
    for _, mark in ipairs(marks) do
        vim.list_extend(cmd, { "-ex", mark.cmd })
    end
    if stop and #marks == 0 then
        vim.list_extend(cmd, { "-ex", "t" .. location(stop.file, stop.line) })
    end
    if script then
        vim.list_extend(cmd, script)
    else
        vim.list_extend(cmd, { "-ex", (#marks > 0 or stop) and "run" or "start" })
    end
    vim.list_extend(cmd, { "--args", file })
    vim.list_extend(cmd, args, 2)
    require("nvimgdb").new("gdb", cmd)
    if session() then
        vim.t.gdb_single_keys = single or nil
        vim.t.ide_root = workdir or root()
        vim.t.ide_launch = {
            program = file, args = vim.list_slice(args, 2), cwd = cwd,
            dir = require("config.cpp_project").profile(vim.t.ide_root).dir,
        }
        previous[vim.fn.getcwd()] = {
            args = args, raw = raw, stop = stop, cwd = cwd, script = script,
            root = vim.t.ide_root, dir = vim.t.ide_launch.dir,
        }
        for _, mark in ipairs(marks) do
            api.nvim_buf_del_extmark(mark.buf, pending, mark.id)
        end
    end
end

function M.debug(program, args, cwd, stop, script)
    local argv = vim.list_extend({ program }, args)
    launch(argv, table.concat(vim.tbl_map(vim.fn.fnameescape, argv), " "), true, cwd, stop, script)
end

local function source(app)
    local win = app:get_win().jump_win
    if win and api.nvim_win_is_valid(win) then
        vim.cmd.stopinsert()
        api.nvim_set_current_win(win)
    end
end

local function switch(app)
    local win = app.client.win
    if api.nvim_get_current_win() == win then
        source(app)
    elseif win and api.nvim_win_is_valid(win) then
        api.nvim_set_current_win(win)
        vim.cmd.startinsert()
    end
end

local function active(action)
    return function()
        local app = session()
        if not app then return notify("按空格 d g 启动 GDB，或用 :GdbLaunch 指定程序") end
        if type(action) == "string" then
            vim.cmd(action)
        else
            action(app)
        end
    end
end

local function prompt(label, default, callback)
    local app = session()
    vim.ui.input({ prompt = label, default = default }, function(expr)
        if session() == app and expr and expr:match("%S") then callback(expr) end
    end)
end

-- GdbCreateWatch queries even as the inferior resumes. Only evaluate in
-- a stopped frame, after nvim-gdb finishes handling the new location.
local panels = {}
local variables = require("config.gdb_vars")
local refresh_delay_ms = 32
local busy_reply = "[GDB busy]"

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
local function update(panel)
    if panel.busy or panels[panel.tab] ~= panel or session() ~= panel.app then return end
    if not api.nvim_win_is_valid(panel.win) or api.nvim_win_get_buf(panel.win) ~= panel.buf then return end
    if panel.deferred then
        variables.render(panel, panel.deferred)
        panel.deferred = nil
        return
    end
    local parser = panel.app:get_parser()
    if not panel.ready or not parser:is_paused() or not parser:is_still() then return end
    panel.ready, panel.busy = false, true
    local version = panel.version
    coroutine.wrap(function()
        local results = {}
        for _, command in ipairs(panel.commands) do
            local ok, value = pcall(panel.app.custom_command_async, panel.app, variables.query(command))
            if panel.version ~= version or panels[panel.tab] ~= panel then break end
            -- A new 'next' can reach GDB before NvimGdbBreak fires. Discard
            -- this whole batch and wait for the parser's next NvimGdbQuery.
            if value == busy_reply or not parser:is_still() then
                panel.busy, panel.ready = false, true
                return
            end
            if not ok or value == nil then
                value = "查询失败"
            elseif value == "" then
                value = "查询超时或结果过大，请缩小观察范围"
            end
            results[#results + 1] = { command = command, value = value }
        end
        panel.busy = false
        if panels[panel.tab] ~= panel then return end
        if panel.version == version then panel.deferred = results end
        -- If the tab was hidden, TabEnter will publish the completed batch.
        update(panel)
    end)()
end

local function refresh(panel)
    cancel_refresh(panel)
    variables.status(panel, panel.items and "更新中 · 上次值" or "正在读取…")
    local version = panel.version
    panel.timer = vim.defer_fn(function()
        if panel.version ~= version then return end
        panel.timer, panel.ready = nil, true
        update(panel)
    end, refresh_delay_ms)
end

local function watch(app, command)
    local tab = api.nvim_get_current_tabpage()
    local panel = panels[tab]
    if not panel or not api.nvim_win_is_valid(panel.win) then
        local vertical = vim.o.columns >= 110
        local buf = api.nvim_create_buf(false, true)
        local win = api.nvim_open_win(buf, false, {
            split = vertical and "right" or "below", win = app:get_win().jump_win,
        })
        panel = { tab = tab, buf = buf, win = win, app = app, commands = {}, version = 0 }
        panels[tab] = panel
        vim.bo[buf].bufhidden = "wipe"
        vim.bo[buf].modifiable = false
        variables.setup(panel)
        if vertical then api.nvim_win_set_width(win, math.floor(vim.o.columns * 0.32)) end
        vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf })
        api.nvim_create_autocmd("BufWipeout", { buffer = buf, once = true, callback = function()
            cancel_refresh(panel)
            if panels[tab] == panel then panels[tab] = nil end
        end })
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
        if not vim.tbl_contains(current, commands[i]) then watch(app, commands[i]) end
    end
end

-- Single-key mode is opt-in. Limit its bindings to the focused source window.
local shortcuts = {
    n = "GdbNext", s = "GdbStep", c = "GdbContinue", f = "GdbFinish",
    b = "GdbBreakpointToggle", p = "GdbEvalWord",
    U = "GdbFrameUp", D = "GdbFrameDown",
}
local hint = "%#DiagnosticWarn# GDB %#WinBar#  n next   s step   c continue   f finish   u 行号↵   b break   p print   U/D frame  %= Esc 编辑  "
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

local function leave_mode()
    vim.t.gdb_single_keys = nil
    unbind()
end

local function bind_source()
    if not vim.t.gdb_single_keys or vim.bo.buftype ~= "" then return end
    local app = session()
    local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
    if not app or app:get_win().jump_win ~= win then return end
    if bound and bound.win == win and bound.buf == buf then return end
    unbind()
    bound = { win = win, buf = buf, bar = vim.wo.winbar, keys = {} }
    local function bind(mode, lhs, action, name, silent)
        local desc = "GDB · " .. name
        table.insert(bound.keys, {
            mode = mode, lhs = lhs, desc = desc, saved = vim.fn.maparg(lhs, mode, false, true),
        })
        vim.keymap.set(mode, lhs, action, { buffer = buf, silent = silent ~= false, nowait = true, desc = desc })
    end
    for lhs, command in pairs(shortcuts) do
        bind("n", lhs, "<cmd>" .. command .. "<CR>", command)
    end
    bind("n", "u", ":Gdb until ", "运行到指定行", false)
    bind("x", "p", ":GdbEvalRange<CR>", "打印选中的表达式")
    bind("n", "<Esc>", leave_mode, "返回普通编辑")
    vim.wo.winbar = hint
end

-- Install the dispatcher before nvim-gdb starts its Python receiver thread.
-- Only the per-session init file is changed, leaving the plugin and ~/.gdbinit alone.
function M.setup_dispatch()
    local backend = require("nvimgdb.backend.gdb")
    if backend.cpp_dispatch then return end
    local launch = backend.get_launch_cmd
    local script = vim.fn.stdpath("config") .. "/gdb/nvim_dispatch.py"
    function backend.get_launch_cmd(client_cmd, tmp_dir, proxy_addr)
        local cmd = launch(client_cmd, tmp_dir, proxy_addr)
        local path = tmp_dir .. "/gdb_init"
        local lines = vim.fn.readfile(path)
        for i, line in ipairs(lines) do
            if line == "nvim-gdb-init " .. proxy_addr then
                lines[i] = ("python _nvimgdb_start(init, %s, %s)"):format(
                    vim.json.encode(proxy_addr), vim.json.encode(busy_reply))
                table.insert(lines, i, "source " .. script)
                assert(vim.fn.writefile(lines, path) == 0, "无法写入 " .. path)
                return cmd
            end
        end
        notify("nvim-gdb 启动脚本已变化，GDB 主线程调度未启用")
        return cmd
    end
    backend.cpp_dispatch = true
end

function M.setup()
    M.setup_dispatch()
    vim.g.nvimgdb_config_override = vim.tbl_extend("keep", vim.g.nvimgdb_config_override or {}, {
        termwin_command = "belowright " .. math.max(6, math.min(16, math.floor(vim.o.lines * 0.30))) .. "new",
        sign_breakpoint_priority = 90,
    })
    local group = api.nvim_create_augroup("CppGdb", { clear = true })
    api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, { group = group, callback = unbind })
    api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, { group = group, callback = bind_source })
    -- GDB may still be fetching breakpoints when the refresh timer expires.
    -- Its parser becomes paused just after the NvimGdbQuery callback returns.
    local function resume_refresh()
        local panel = panels[api.nvim_get_current_tabpage()]
        if panel and (panel.ready or panel.deferred) then vim.schedule(function() update(panel) end) end
    end
    api.nvim_create_autocmd("TabEnter", { group = group, callback = resume_refresh })
    api.nvim_create_autocmd("User", { group = group, pattern = "NvimGdbQuery", callback = resume_refresh })
    -- Keep the console focused for consecutive print/backtrace commands.
    local return_to_code = {}
    api.nvim_create_autocmd("User", {
        group = group,
        pattern = { "NvimGdbStart", "NvimGdbBreak", "NvimGdbContinue", "NvimGdbCleanup" },
        callback = function(event)
            local tab = api.nvim_get_current_tabpage()
            local panel = panels[tab]
            if event.match == "NvimGdbCleanup" then leave_mode() end
            if event.match ~= "NvimGdbBreak" then
                return_to_code[tab] = event.match ~= "NvimGdbCleanup" or nil
                if not panel then return end
                cancel_refresh(panel)
                if event.match == "NvimGdbCleanup" then
                    panels[tab] = nil
                    if api.nvim_win_is_valid(panel.win) then api.nvim_win_close(panel.win, true) end
                else
                    variables.status(panel, "运行中 · 上次值")
                end
                return
            end
            if panel then refresh(panel) end
            if vim.t.gdb_single_keys then vim.schedule(bind_source) end
            if not return_to_code[tab] then return end
            return_to_code[tab] = nil
            local app = session()
            if app and api.nvim_get_current_win() == app.client.win then
                vim.schedule(function()
                    if session() == app and api.nvim_get_current_win() == app.client.win then source(app) end
                end)
            end
        end,
    })
    api.nvim_create_user_command("GdbLaunch", function(o) launch(o.fargs, o.args, o.bang) end, {
        bang = true, nargs = "*", complete = "file", desc = "Debug executable [args] (! for single keys)",
    })

    local function map(key, action, description)
        vim.keymap.set("n", key, action, { desc = "GDB · " .. description })
    end
    local function start_or_continue(single)
        if session() then return vim.cmd.GdbContinue() end
        local last = previous[vim.fn.getcwd()]
        if last then
            local project = require("config.cpp_project")
            if project.current() ~= last.root or project.profile(last.root).dir ~= last.dir then
                return notify("工程或配置已切换，请用空格 c D 或 :DebugProfile 选择目标")
            end
            return launch(last.args, last.raw, single, last.cwd, last.stop, last.script)
        end
        edit_target(single)
    end
    map("<F5>", start_or_continue, "启动 / 继续")
    map("<F9>", toggle, "切换断点（可在启动前设置）")
    map("<leader>dg", function()
        local app = session()
        if not app then return start_or_continue(true) end
        if vim.t.gdb_single_keys then return leave_mode() end
        source(app)
        vim.t.gdb_single_keys = true
        bind_source()
    end, "启动或切换单键模式")
    map("<leader>dm", toggle, "切换断点（可在启动前设置）")
    map("<leader>ds", ":GdbLaunch ", "指定可执行文件和参数")
    map("<leader>da", edit_target, "编辑上次启动命令")
    map("<leader>de", active("GdbDebugStop"), "结束会话")
    map("<leader>dc", function()
        if session() then return vim.cmd.GdbBreakpointClearAll() end
        for _, mark in ipairs(pending_in(root())) do
            api.nvim_buf_del_extmark(mark.buf, pending, mark.id)
        end
    end, "清除当前会话或项目的预设断点")
    map("<leader>dt", active(switch), "源码 / 终端")
    map("<leader>di", active("GdbInterrupt"), "中断运行")
    map("<leader>du", active("GdbRun"), "重新运行程序")
    map("<leader>dk", active("GdbLopenBacktrace"), "调用栈")
    map("<leader>dB", active("GdbLopenBreakpoints"), "断点列表")
    map("<leader>dv", active(function(app) watch(app, "info locals") end), "切换局部变量窗口")
    map("<leader>dw", active(function(app)
        prompt("Watch: ", vim.fn.expand("<cword>"), function(expr)
            watch(app, "print " .. expr)
        end)
    end), "切换表达式观察窗口")
    map("<leader>df", active(function(app)
        if vim.bo.buftype ~= "" then return notify("请在源码行设置条件断点") end
        local cmd = location(api.nvim_buf_get_name(0), api.nvim_win_get_cursor(0)[1])
        prompt("Break if: ", "", function(expr) app:send(cmd .. " if " .. expr) end)
    end), "当前行条件断点")
end

return M
