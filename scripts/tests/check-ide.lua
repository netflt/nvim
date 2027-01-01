-- nvim -l ~/.config/nvim/scripts/tests/check-ide.lua
-- Real CMake + CTest and Neovim process tests, with no project or plugin writes.
local api = vim.api
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p", 448)
vim.env.XDG_STATE_HOME = dir .. "/state"
local script = vim.fs.abspath(debug.getinfo(1, "S").source:sub(2))
local config = assert(vim.fs.root(script, "init.lua"), "Could not locate the Neovim configuration")
vim.opt.rtp:prepend(config)
local function check_gdb_signs()
    -- Simulate the text-only signs created by nvim-gdb without loading the plugin.
    local group = api.nvim_create_augroup("TestGdbSigns", {})
    require("ide.gdb").setup_signs(group)
    local config = vim.g.nvimgdb_config_override
    vim.fn.sign_define("GdbCurrentLine", { text = config.sign_current_line })
    for i, icon in ipairs(config.sign_breakpoint) do
        assert(vim.fn.strdisplaywidth(icon) <= 2)
        vim.fn.sign_define("GdbBreakpoint" .. i, { text = icon })
    end
    local signs = {
        GdbCurrentLine = { "", "GdbCurrentLine" },
        GdbBreakpoint1 = { "󰯰", "GdbBreakpoint" },
        GdbBreakpoint2 = { "󰯰²", "GdbMultipleBreakpoints" },
        GdbBreakpoint10 = { "󰯰ⁿ", "GdbMultipleBreakpoints" },
        GdbConditionalBreakpoint = { "󰯳", "GdbBreakpoint" },
        GdbLogPoint = { "", "GdbLogPoint" },
    }
    api.nvim_exec_autocmds("User", { group = group, pattern = "NvimGdbStart" })
    for name, spec in pairs(signs) do
        local sign = vim.fn.sign_getdefined(name)[1]
        assert(vim.trim(sign.text) == spec[1] and sign.texthl == spec[2], name)
    end
    local groups =
        { "GdbCurrentLine", "GdbBreakpoint", "GdbMultipleBreakpoints", "GdbPendingBreakpoint", "GdbLogPoint" }
    for _, name in ipairs(groups) do
        api.nvim_set_hl(0, name, {})
    end
    api.nvim_exec_autocmds("ColorScheme", { group = group })
    local seen = {}
    for _, name in ipairs(groups) do
        local hl = api.nvim_get_hl(0, { name = name })
        assert(hl.fg and hl.ctermfg and hl.bold and not seen[hl.fg], name)
        seen[hl.fg] = true
    end
end

local function check_debug_scroll()
    -- Use the native screen size for mouse input in a headless session.
    local source = api.nvim_get_current_win()
    local sidebar = api.nvim_open_win(api.nvim_create_buf(false, true), false, { win = -1, split = "left", width = 15 })
    local group = api.nvim_create_augroup("TestGdbWheel", {})
    local tab = api.nvim_get_current_tabpage()
    local old, listeners = package.loaded.nvimgdb, vim.on_key()
    local apps = { [tab] = { get_win = function() return { jump_win = source } end } }
    package.loaded.nvimgdb = { apps = apps }
    require("ide.gdb").setup_scroll(group)
    api.nvim_exec_autocmds("User", { group = group, pattern = "NvimGdbStart" })
    local opts = vim.wo[source][0]
    local list, chars = opts.list, opts.listchars
    opts.list, opts.listchars = true, "space:·"
    vim.cmd.redraw()
    local function scroll(column, ticks)
        -- Set the pointer position, then deliver wheel input synchronously in -l mode.
        api.nvim_input_mouse("wheel", "down", "", 0, 2, column)
        api.nvim_feedkeys(vim.keycode("<ScrollWheelDown>"):rep(ticks), "nxt", false)
    end
    local function restored() return opts.listchars == "space:·" and vim.b.snacks_indent == nil end
    scroll(5, 4) -- The mouse is over Neo-tree.
    scroll(22, 1)
    assert(restored())
    scroll(22, 4)
    assert(opts.listchars ~= "space:·" and vim.b.snacks_indent == false)
    assert(vim.wait(500, restored))
    scroll(22, 4)
    vim.cmd.split()
    assert(restored() and vim.wo.listchars == "space:·")
    vim.cmd.close()
    vim.b.snacks_indent = false
    scroll(22, 4)
    apps[tab] = nil
    api.nvim_exec_autocmds("User", { group = group, pattern = "NvimGdbCleanup" })
    assert(opts.listchars == "space:·" and vim.b.snacks_indent == false)
    assert(vim.on_key() == listeners)
    vim.b.snacks_indent = nil
    opts.list, opts.listchars = list, chars
    package.loaded.nvimgdb = old
    api.nvim_del_augroup_by_id(group)
    api.nvim_win_close(sidebar, true)
end

local function check_variables_layout()
    local vars = require("ide.gdb.variables")
    local source = api.nvim_get_current_win()
    local function resize(columns)
        vim.o.columns = columns
        vim.cmd("wincmd =") -- Apply the new width in a headless session.
    end
    local columns = vim.o.columns
    local anchor = vim.g.gdb_variables_anchor
    resize(210)
    local console = api.nvim_open_win(api.nvim_create_buf(false, true), false, { win = source, split = "below" })
    local function open()
        local win = vars.open(api.nvim_create_buf(false, true), source, console)
        assert(api.nvim_get_current_win() == source, "Variables took focus")
        return win
    end
    vim.g.gdb_variables_anchor = nil
    local height = api.nvim_win_get_height(source)
    local win = open()
    assert(api.nvim_win_get_width(source) == 210 and api.nvim_win_get_height(source) == height)
    assert(api.nvim_win_get_width(win) == 67 and vim.fn.win_screenpos(win)[1] == vim.fn.win_screenpos(console)[1])
    assert(vim.wo[win].winfixheight and vim.wo[win].winfixwidth)
    api.nvim_win_close(win, true)

    -- Variables must share the bottom row with GDB without moving the left sidebar.
    local sidebar = api.nvim_open_win(api.nvim_create_buf(false, true), false, { win = -1, split = "left", width = 40 })
    vim.wo[sidebar].winfixwidth = true
    vim.bo[api.nvim_win_get_buf(sidebar)].filetype = "neo-tree"
    local function check_sidebar()
        assert(api.nvim_win_get_width(sidebar) == 40 and api.nvim_win_get_width(source) == 169)
        assert(api.nvim_win_get_position(sidebar)[1] == api.nvim_win_get_position(source)[1])
        assert(api.nvim_win_get_position(sidebar)[2] == 0 and api.nvim_win_get_position(console)[2] == 41)
    end
    win = open()
    check_sidebar()
    assert(api.nvim_win_get_height(source) == height)
    assert(api.nvim_win_get_position(win)[1] == api.nvim_win_get_position(console)[1])
    api.nvim_win_close(win, true)
    check_sidebar()
    api.nvim_win_close(sidebar, true)

    vim.g.gdb_variables_anchor = "source"
    win = open()
    assert(api.nvim_win_get_width(console) == 210 and api.nvim_win_get_width(source) < 210)
    api.nvim_win_close(win, true)
    vim.g.gdb_variables_anchor = nil
    resize(94)
    win = open()
    assert(api.nvim_win_get_width(win) == 94 and api.nvim_win_get_width(source) == 94)
    api.nvim_win_close(win, true)
    api.nvim_win_close(console, true)
    resize(columns)
    vim.g.gdb_variables_anchor = anchor
end

local function check_pointers(vars, panel, program)
    -- GDB can read initialized globals from the test binary without running it.
    local query = vars.query
    local result = vim.system({
        "gdb",
        "-nx",
        "-q",
        "--batch",
        program,
        "-ex",
        "source " .. config .. "/scripts/gdb/nvim_dispatch.py",
        "-ex",
        "python _nvimgdb_variables()",
        "-ex",
        query("print &child", "reset"),
        "-ex",
        "echo \\n",
        "-ex",
        query(1, "deref"),
        "-ex",
        "echo \\n",
        "-ex",
        query(2, "deref"),
        "-ex",
        "echo \\n",
        "-ex",
        query("print (int *)0", "read"),
        "-ex",
        "echo \\n",
        "-ex",
        query("print (void *)&child", "read"),
        "-ex",
        "echo \\n",
        "-ex",
        "output &child",
    }, { text = true }):wait(5000)
    assert(result.code == 0, result.stderr)
    local ptr, object, scalar, null, opaque, console = result.stdout:match("^(.-)\n({.-})\n(.-)\n(.-)\n(.-)\n(.*)")
    assert(ptr and ptr:match("^@ptr1@") and object:find("@ptr2@") and scalar == "14", result.stdout)
    assert(not (null .. opaque .. console):find("@ptr") and ptr:find("Node"))

    local function render(value)
        vars.render(panel, {
            { command = "print &child", value = value },
            { command = "info locals", value = "n = 0x1234\np = " .. ptr },
        })
    end
    render(ptr)
    local enter = vim.fn.maparg("<CR>", "n", false, true).callback
    local calls = 0
    panel.expand = function(item)
        calls = calls + 1
        assert(item.pointer == calls)
        vars.expand(panel, item, item.pointer == 1 and object or scalar)
    end
    assert(not panel.items[4].pointer and panel.items[5].pointer == 1)
    api.nvim_win_set_cursor(0, { 3, 0 })
    assert(vim.fn.getline(3):match("^▸") and not vim.fn.getline(3):find("@ptr"))
    enter()
    assert(vim.fn.foldclosed(3) == -1 and vim.fn.getline(4):find("weight"))
    api.nvim_win_set_cursor(0, { 5, 0 })
    enter()
    assert(vim.fn.getline(6):find("14") and vim.fn.foldclosed(5) == -1)
    enter()
    assert(vim.fn.foldclosed(5) == 5)
    enter()
    assert(calls == 2)
    render(ptr:gsub("@ptr1@", "@ptr3@"))
    assert(vim.fn.getline(3):match("^▸") and not vim.fn.getline(4):find("weight"))
    render(ptr:gsub("@ptr1@", "@ptr4@"))
    assert(panel.rows[3].item.pointer == 4)
end

local function check_cache()
    local cache = require("ide.cache").new(2)
    cache.put("a", 1)
    cache.put("b", 2)
    assert(cache.get("a") == 1)
    cache.put("c", 3)
    assert(not cache.get("b") and cache.get("a") == 1 and cache.get("c") == 3)
    cache.put("a", 4)
    cache.remove("a")
    assert(not cache.get("a") and cache.get("c") == 3)
end

local function check_database_selection()
    local project = require("ide.project.workspace")
    local root = dir .. "/presets"
    local first, second = root .. "/build/alpha", root .. "/out/build/beta"
    local function database(path, time)
        vim.fn.mkdir(path, "p")
        vim.fn.writefile({ "CMAKE_HOME_DIRECTORY:INTERNAL=" .. root }, path .. "/CMakeCache.txt")
        vim.fn.writefile({ "[]" }, path .. "/compile_commands.json")
        assert(vim.uv.fs_utime(path .. "/compile_commands.json", time, time))
    end
    database(first, 1000)
    database(second, 1001)
    vim.fn.writefile({ '{"version":3,"configurePresets":[]}' }, root .. "/CMakePresets.json")
    assert(project.database_dir(root) == second, "Did not select the newest compilation database")
    assert(project.select_profile(root, first))
    assert(project.database_dir(root) == first, "Ignored explicit build selection")
    assert(project.select_profile(root, ""))
    assert(project.database_dir(root) == second, "Did not resume automatic detection")
    database(first, 1001)
    assert(project.database_dir(root) == first, "Inconsistent ordering for equal timestamps")
    vim.fn.writefile({ "CMAKE_HOME_DIRECTORY:INTERNAL=" .. dir }, first .. "/CMakeCache.txt")
    assert(project.database_dir(root) == second, "Accepted another project's compilation database")
end

local function check()
    check_cache()
    check_database_selection()
    local root = dir .. "/test project"
    local other = dir .. "/second"
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(other, "p")
    vim.fn.writefile({
        "cmake_minimum_required(VERSION 3.21)",
        "project(smoke LANGUAGES CXX)",
        "add_executable(driver main.cpp)",
        "enable_testing()",
        'add_test(NAME "a.case+1" COMMAND driver)',
        "add_test(NAME aXcase11 COMMAND driver fail)",
        'add_test(NAME toggle COMMAND /usr/bin/test -f "${CMAKE_SOURCE_DIR}/ok")',
        "add_test(NAME disabled COMMAND driver)",
        "set_tests_properties(disabled PROPERTIES DISABLED TRUE)",
        "add_test(NAME skipped COMMAND driver)",
        "set_tests_properties(skipped PROPERTIES SKIP_RETURN_CODE 0)",
        "add_test(NAME missing COMMAND ${CMAKE_CURRENT_BINARY_DIR}/missing)",
    }, root .. "/CMakeLists.txt")
    vim.fn.writefile({
        "struct Node { int weight; int *data; };",
        "int count = 14;",
        "Node child = {14, &count};",
        "int main(int n, char**) { return n > 1; }",
    }, root .. "/main.cpp")
    vim.cmd("cd " .. vim.fn.fnameescape(root))
    vim.cmd("edit main.cpp")
    vim.bo.filetype = "cpp"
    require("ide.commands")
    local p = require("ide.project.workspace")
    local tasks = require("ide.tasks")
    local state = require("ide.state")
    assert(vim.startswith(vim.fn.stdpath("state"), dir .. "/"))
    local function wait(fn) assert(vim.wait(15000, fn, 15), "timeout") end
    local function idle()
        wait(function() return not tasks.active(root) end)
    end
    assert(p.current() == root)
    vim.cmd("ProjectProfile Debug")
    idle()
    local build = root .. "/build/Debug"
    assert(p.database_dir(root) == build and p.build_dir(root) == build)
    local original = vim.fn.getline(1)
    vim.fn.setline(1, "// unsaved")
    vim.cmd("ProjectBuild")
    assert(not tasks.active(root), "Default build ignored an unsaved file")
    vim.fn.setline(1, original)
    vim.cmd.write()
    vim.cmd("ProjectTarget driver")
    vim.cmd("ProjectArgs hello")
    assert(state.read(root, "profile").target == "driver")
    assert(state.read(root, "profile").args[1] == "hello")
    assert(p.profile(other).dir == nil)
    vim.fn.mkdir(root .. "/flags")
    vim.fn.writefile({ "-std=c++17" }, root .. "/flags/compile_flags.txt")
    vim.cmd("CppBuildDir flags")
    assert(p.database_dir(root) == root .. "/flags" and p.build_dir(root) == build)
    assert(p.profile(root).target == "driver" and p.profile(root).args[1] == "hello")
    assert(vim.deep_equal(p.profile(root), state.read(root, "profile")))
    vim.cmd("CppBuildDir")
    assert(p.database_dir(root) == build and p.profile(root).target == "driver")
    vim.cmd("ProjectBuild")
    idle()
    assert(vim.fn.executable(build .. "/driver") == 1)
    local cpp = require("ide.project.build")
    local cmake = require("ide.project.cmake")
    local ctx = cpp.context()
    -- The bigfile fallback changes filetype without changing the compiler input.
    local large = api.nvim_create_buf(true, false)
    api.nvim_buf_set_name(large, root .. "/generated.hpp")
    vim.bo[large].filetype = "bigfile"
    api.nvim_buf_set_lines(large, 0, -1, false, { "// unsaved" })
    vim.cmd("ProjectBuild")
    assert(not tasks.active(root), "Build ignored modified bigfile")
    api.nvim_buf_delete(large, { force = true })
    local launched = false
    cpp.run(ctx, cmake.targets(ctx, false)[1], function() launched = true end)
    local active = assert(tasks.active(root))
    vim.cmd("ProjectArgs changed")
    idle()
    assert(active.status == "Succeeded" and not launched, "Launched with stale arguments")
    vim.cmd("ProjectArgs hello")
    tasks.terminal(ctx, { "sleep", "60" })
    local program = assert(tasks.active(root))
    vim.cmd("TaskStop")
    idle()
    assert(program.status == "Canceled" and tasks.count() == 0)
    vim.cmd.close()
    assert(vim.deep_equal(cpp.config_args({ config = "Release" }, { "ctest" }, "-C"), { "ctest", "-C", "Release" }))
    assert(vim.deep_equal(cpp.config_args({ config = "Debug" }, { "cmake" }), { "cmake", "--config", "Debug" }))
    local target = cmake.targets(ctx, true)[1]
    target.stop = { line = 1 }
    assert(not cmake.targets(ctx, false)[1].stop, "Cached targets leaked test-specific state")
    vim.fn.writefile({ "add_executable(extra main.cpp)" }, root .. "/CMakeLists.txt", "a")
    vim.cmd("ProjectReload")
    idle()
    assert(#cmake.targets(ctx, true) == 2, "Stale target cache after CMake regeneration")
    assert(p.profile(root).args[1] == "hello")
    vim.cmd("TestExplorer")
    idle()
    assert(vim.fn.getline(4):find("a.case+1", 1, true))
    vim.fn.maparg("<CR>", "n", false, true).callback()
    wait(function() return state.read(build, "results")["a.case+1"] ~= nil end)
    local results = state.read(build, "results")
    assert(results["a.case+1"].status == "passed" and not results.aXcase11)
    local explorer = api.nvim_get_current_buf()
    vim.cmd("TestAll")
    wait(function() return state.read(build, "results").aXcase11 ~= nil end)
    results = state.read(build, "results")
    assert(results.aXcase11.status == "failed")
    assert(
        results.disabled.status == "disabled"
            and results.skipped.status == "skipped"
            and results.missing.status == "notrun",
        vim.inspect(results)
    )
    assert(results.toggle.status == "failed")
    vim.fn.writefile({}, root .. "/ok")
    vim.cmd("TestFailed")
    wait(function() return state.read(build, "results").toggle.status == "passed" end)
    local lines = api.nvim_buf_get_lines(explorer, 0, -1, false)
    assert(vim.iter(lines):any(function(line) return line:match("^passed.*toggle$") end), "Stale test panel")
    vim.fn.delete(root .. "/ok")
    vim.cmd("TestAll")
    wait(function() return state.read(build, "results").toggle.status == "failed" end)
    vim.fn.writefile({}, root .. "/ok")
    vim.cmd("TaskRepeat")
    wait(function() return state.read(build, "results").toggle.status == "passed" end)
    assert(vim.bo.buftype == "quickfix")
    vim.cmd.cclose()
    vim.cmd.close()
    local parsed
    tasks.run(
        { root = root },
        { "sh", "-c", [[echo '{"ok":true}'; echo warning >&2]] },
        function(ok, text) parsed = ok and vim.json.decode(text).ok end,
        { stdout_only = true }
    )
    idle()
    assert(parsed)
    vim.cmd("lcd flags")
    vim.cmd("TaskRun ./build/Debug/driver")
    local relative = assert(tasks.active(root), "Relative task path was resolved outside the project")
    idle()
    assert(relative.status == "Succeeded")
    tasks.run({ root = root }, { "sh", "-c", "sleep 0.1; echo 'main.cpp:2:3: error: original'; exit 1" })
    vim.cmd("ProjectSelect " .. other)
    vim.fn.writefile({ "different file" }, other .. "/main.cpp")
    vim.cmd("edit main.cpp")
    vim.fn.setqflist({}, " ", { title = "other", items = { { bufnr = api.nvim_get_current_buf(), lnum = 1 } } })
    idle()
    assert(vim.fn.getqflist({ title = 0 }).title == "other", "Background failure replaced quickfix")
    vim.cmd.tabclose()
    vim.cmd("TaskLog")
    vim.fn.maparg("c", "n", false, true).callback()
    local issue = vim.fn.getqflist()[1]
    assert(issue.lnum == 2 and api.nvim_buf_get_name(issue.bufnr) == root .. "/main.cpp", vim.inspect(issue))
    vim.cmd.cclose()
    vim.cmd.only()
    vim.cmd("lcd " .. vim.fn.fnameescape(root))
    local ended = false
    tasks.run({ root = root }, { "sleep", "60" }, function() error("cancelled callback") end)
    local job = tasks.active(root)
    tasks.run({ root = other }, { "printf", "%s", "a b" }, function(ok, output) ended = ok and output == "a b" end)
    tasks.cancel(root)
    wait(function() return ended and not tasks.active(root) end)
    assert(job.status == "Canceled")
    local bounded
    tasks.run(
        { root = root },
        { "python3", "-c", "print('x\\n'*400000)" },
        function(ok, log, truncated) bounded = ok and truncated and #log <= 512 * 1024 end
    )
    idle()
    assert(bounded)
    check_gdb_signs()
    check_debug_scroll()
    check_variables_layout()
    local panel = { buf = api.nvim_create_buf(false, true), win = api.nvim_get_current_win() }
    api.nvim_win_set_buf(panel.win, panel.buf)
    local vars = require("ide.gdb.variables")
    vars.setup(panel)
    local function render(n)
        vars.render(panel, {
            {
                command = "info locals",
                value = "n = " .. n .. "\nv = std::vector of length 1, capacity 4 = {\n [0] = 8\n}",
            },
        })
    end
    render(1)
    assert(vim.fn.foldclosed(4) == 4)
    assert(vim.fn.getline(1):match("^Locals%s+│ Value$"))
    assert(vim.wo.winbar:find("GDB · Variables", 1, true))
    render(2)
    assert(panel.items[2].hl == "DiffText" and panel.items[3].value == "vector")
    render(2)
    assert(panel.items[2].hl == "Number")
    vars.render(panel, { { command = "print n", value = "Query failed" } })
    assert(vim.fn.getline(1):match("^Watches%s+│ Value$"))
    assert(panel.items[2].hl == "DiagnosticWarn")
    if vim.fn.executable("gdb") == 1 then check_pointers(vars, panel, build .. "/driver") end
    vim.cmd("cd " .. vim.fn.fnameescape(config))
end
local ok, err = xpcall(check, debug.traceback)
vim.fn.delete(dir, "rf")
if not ok then error(err) end
print("IDE smoke tests passed")
