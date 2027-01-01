-- Public GDB entry points. Loaded by nvim-gdb on the first debug action.
local api = vim.api
local breakpoints = require("ide.gdb.breakpoints")
local project = require("ide.project.workspace")
local session = require("ide.gdb.session")
local source = require("ide.gdb.source")
local watches = require("ide.gdb.watches")
local notify = session.notify
local previous = {}

local M = {
    setup_dispatch = session.setup_dispatch,
    setup_signs = breakpoints.setup_signs,
    setup_scroll = source.setup_scroll,
    watches = watches.watches,
    restore_watches = watches.restore_watches,
}

-- Keep targets in memory, separately for each working directory.
local function edit_target(single)
    local last = previous[vim.fn.getcwd()]
    api.nvim_feedkeys((single and ":GdbLaunch! " or ":GdbLaunch ") .. (last and last.raw or ""), "n", false)
end

local function launch(args, raw, single, workdir, stop)
    if session.current() then return notify("Press Space d e to stop the current session first.") end
    if not args or #args == 0 then return edit_target(single) end
    if vim.fn.executable("gdb") == 0 then return notify("GDB was not found on PATH.") end

    -- Capture the source project before GDB switches buffers. The program
    -- may run from a different directory, including on a saved launch.
    local root, origin = project.current(), vim.fn.getcwd()
    local cwd = workdir or origin
    local file = vim.fn.fnamemodify(vim.fs.normalize(args[1]), ":p")
    if vim.fn.executable(file) == 0 then file = vim.fn.exepath(args[1]) end
    if file == "" then return notify("Executable not found · " .. args[1]) end

    local marks = breakpoints.pending_in(root)
    local cmd = { "gdb", "-q", "--cd=" .. cwd, "-ex", "set pagination off" }
    for _, mark in ipairs(marks) do
        vim.list_extend(cmd, { "-ex", mark.cmd })
    end
    if stop and #marks == 0 then vim.list_extend(cmd, { "-ex", "t" .. breakpoints.location(stop.file, stop.line) }) end
    vim.list_extend(cmd, { "-ex", (#marks > 0 or stop) and "run" or "start" })
    vim.list_extend(cmd, { "--args", file })
    vim.list_extend(cmd, args, 2)
    require("nvimgdb").new("gdb", cmd)
    local app = session.current()
    if app then
        vim.t.gdb_single_keys = single or nil
        app.ide_root = root
        app.ide_launch = {
            program = file,
            args = vim.list_slice(args, 2),
            cwd = cwd,
            dir = project.profile(root).dir,
        }
        previous[origin] = {
            args = args,
            raw = raw,
            stop = stop,
            cwd = cwd,
            root = root,
            dir = app.ide_launch.dir,
        }
        breakpoints.remove(marks)
    end
end

function M.debug(program, args, cwd, stop)
    local argv = vim.list_extend({ program }, args)
    launch(argv, table.concat(vim.tbl_map(vim.fn.fnameescape, argv), " "), true, cwd, stop)
end

local function active(action)
    return function()
        local app = session.current()
        if not app then return notify("Press Space d g to start GDB or use :GdbLaunch to select a program.") end
        if type(action) == "string" then
            vim.cmd(action)
        else
            action(app)
        end
    end
end

local function prompt(label, default, callback)
    local app = session.current()
    vim.ui.input({ prompt = label, default = default }, function(expr)
        if session.current() == app and expr and expr:match("%S") then callback(expr) end
    end)
end

local function setup_events(group)
    -- Keep the console focused for consecutive print/backtrace commands.
    local return_to_code = {}
    api.nvim_create_autocmd("User", {
        group = group,
        pattern = { "NvimGdbStart", "NvimGdbBreak", "NvimGdbContinue", "NvimGdbCleanup" },
        callback = function(event)
            local tab = api.nvim_get_current_tabpage()
            if event.match == "NvimGdbStart" then
                session.attach(session.current(), tab)
            elseif event.match == "NvimGdbCleanup" then
                -- Closing a different tab can also fire this event.
                if session.current() then return end
                source.leave()
            end
            watches.handle_event(tab, event.match)
            if event.match ~= "NvimGdbBreak" then
                return_to_code[tab] = event.match ~= "NvimGdbCleanup" or nil
                return
            end
            if vim.t.gdb_single_keys then vim.schedule(source.bind) end
            if not return_to_code[tab] then return end
            return_to_code[tab] = nil
            local app = session.current()
            if app and api.nvim_get_current_win() == app.client.win then
                vim.schedule(function()
                    if session.current() == app and api.nvim_get_current_win() == app.client.win then
                        source.focus(app)
                    end
                end)
            end
        end,
    })
end

local function setup_commands()
    api.nvim_create_user_command("GdbLaunch", function(o) launch(o.fargs, o.args, o.bang) end, {
        bang = true,
        nargs = "*",
        complete = "file",
        desc = "Debug an executable with optional arguments. Use ! for single-key mode.",
    })
    api.nvim_create_user_command("GdbStartSingle", function(o)
        if vim.fn.executable(o.fargs[1]) == 0 then return notify("Debugger not found · " .. o.fargs[1]) end
        -- GdbStart can open a new tab. Enable the mode only after it succeeds.
        vim.cmd.GdbStart(o.fargs)
        if session.current() then vim.t.gdb_single_keys = true end
    end, { nargs = "+", complete = "shellcmd", desc = "Start GDB with single-key mode in the source window" })
end

local function setup_keys()
    local function map(key, action, description) vim.keymap.set("n", key, action, { desc = "GDB · " .. description }) end
    local function start_debugging()
        local last = previous[vim.fn.getcwd()]
        if last then
            if
                project.current() ~= last.root
                or project.profile(last.root).dir ~= last.dir
                or (last.dir and project.build_dir(last.root) ~= last.dir)
            then
                return notify(
                    "The project or build profile changed. Use Space c Shift+D or :DebugProfile to select a target."
                )
            end
            return launch(last.args, last.raw, true, last.cwd, last.stop)
        end
        edit_target(true)
    end
    map("<leader>dg", function()
        local app = session.current()
        if not app then return start_debugging() end
        if vim.t.gdb_single_keys then return source.leave() end
        source.focus(app)
        vim.t.gdb_single_keys = true
        source.bind()
    end, "Start GDB or toggle single-key mode")
    map("<leader>dd", ":GdbStartSingle gdb -q ", "Start with custom options and single-key mode")
    map("<leader>dm", breakpoints.toggle, "Toggle breakpoint")
    map("<leader>ds", ":GdbLaunch ", "Set executable and arguments")
    map("<leader>da", edit_target, "Edit the last launch command")
    map("<leader>de", active("GdbDebugStop"), "Stop debugging")
    map("<leader>dc", function()
        if session.current() then return vim.cmd.GdbBreakpointClearAll() end
        breakpoints.remove(breakpoints.pending_in(project.current()))
    end, "Clear active or pending breakpoints")
    map("<leader>dt", active(source.switch), "Switch between source and console")
    map("<leader>di", active("GdbInterrupt"), "Interrupt execution")
    map("<leader>du", active("GdbRun"), "Restart the program")
    map("<leader>dk", active("GdbLopenBacktrace"), "Show call stack")
    map("<leader>dB", active("GdbLopenBreakpoints"), "List breakpoints")
    map("<leader>dv", active(function(app) watches.toggle(app, "info locals") end), "Toggle local variables")
    map(
        "<leader>dw",
        active(function(app)
            prompt(
                "Watch expression: ",
                vim.fn.expand("<cword>"),
                function(expr) watches.toggle(app, "print " .. expr) end
            )
        end),
        "Add or remove a watch expression"
    )
    map(
        "<leader>df",
        active(function(app)
            if vim.bo.buftype ~= "" then
                return notify("Place the cursor on a source line to set a conditional breakpoint.")
            end
            local cmd = breakpoints.location(api.nvim_buf_get_name(0), api.nvim_win_get_cursor(0)[1])
            prompt("Breakpoint condition: ", "", function(expr) app:send("%s", cmd .. " if " .. expr) end)
        end),
        "Set a conditional breakpoint"
    )
end

function M.setup()
    M.setup_dispatch()
    vim.g.nvimgdb_config_override = vim.tbl_extend("keep", vim.g.nvimgdb_config_override or {}, {
        termwin_command = "belowright " .. math.max(6, math.min(16, math.floor(vim.o.lines * 0.30))) .. "new",
    })
    local group = api.nvim_create_augroup("CppGdb", { clear = true })
    M.setup_signs(group)
    source.setup(group)
    watches.setup(group)
    setup_events(group)
    setup_commands()
    setup_keys()
end

return M
