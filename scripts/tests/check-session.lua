-- nvim -l ~/.config/nvim/scripts/tests/check-session.lua
-- Run real plugins in a fresh editor, with disposable source files and state.
local api = vim.api
local script = vim.fs.abspath(debug.getinfo(1, "S").source:sub(2))
if not vim.env.IDE_TEST_ROOT then
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p", 448)
    local function run()
        vim.fn.writefile({ "int main() {", "    int x = 1;", "    return x - 1;", "}" }, root .. "/main.cpp")
        local build = vim.system({ "c++", "-g", "-O0", "main.cpp", "-o", "driver" }, { cwd = root }):wait()
        assert(build.code == 0, build.stderr)
        local cmd =
            [[stty rows 42 cols 157; exec "$IDE_NVIM" -i NONE -n main.cpp "+lua dofile(vim.env.IDE_TEST_SCRIPT)"]]
        local result = vim.system({ "script", "-qefc", cmd, "/dev/null" }, {
            cwd = root,
            env = {
                IDE_TEST_ROOT = root,
                IDE_TEST_SCRIPT = script,
                IDE_NVIM = vim.v.progpath,
                TERM = "xterm-256color",
                XDG_STATE_HOME = root .. "/state",
            },
            text = true,
        }):wait(30000)
        local report = root .. "/result"
        assert(vim.fn.filereadable(report) == 1, "No test report. " .. result.stderr)
        local message = table.concat(vim.fn.readfile(report), "\n")
        assert(result.code == 0 and message == "passed", message)
    end
    local ok, err = xpcall(run, debug.traceback)
    vim.fn.delete(root, "rf")
    if not ok then error(err) end
    print("Session tests passed")
    return
end

local function projects(root, wait)
    local p = require("ide.project.workspace")
    local tasks = require("ide.tasks")
    local state = require("ide.state")
    local other = root .. "/other"
    local function configure(dir)
        vim.fn.mkdir(dir, "p")
        vim.fn.writefile({
            "cmake_minimum_required(VERSION 3.21)",
            "project(example LANGUAGES CXX)",
            "add_executable(example main.cpp)",
        }, dir .. "/CMakeLists.txt")
        local build = dir .. "/build/Debug"
        vim.fn.mkdir(build .. "/.cmake/api/v1/query", "p")
        vim.fn.writefile({}, build .. "/.cmake/api/v1/query/codemodel-v2")
        local r = vim.system({ "cmake", "-S", dir, "-B", build, "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" }):wait()
        assert(r.code == 0, r.stderr)
        return build
    end
    local first = configure(root)
    vim.fn.mkdir(other, "p")
    vim.fn.writefile({ "int main() { return 0; }" }, other .. "/main.cpp")
    local second = configure(other)
    local cm = require("cmake-tools")
    api.nvim_clear_autocmds({ group = "cmaketools", event = "VimLeavePre" })
    cm.get_config():update_build_dir(first, first)
    local alternate = root .. "/build/alternate"
    vim.fn.mkdir(alternate, "p")
    vim.fn.writefile({ "CMAKE_HOME_DIRECTORY:INTERNAL=" .. root }, alternate .. "/CMakeCache.txt")
    vim.fn.writefile({ "[]" }, alternate .. "/compile_commands.json")
    assert(vim.uv.fs_symlink(alternate .. "/compile_commands.json", root .. "/compile_commands.json"))
    assert(p.build_dir(root) == first and p.database_dir(root) == first, "Build and clangd disagree")
    require("ide.project.build").context()
    wait(function()
        local c = vim.lsp.get_clients({ name = "clangd", bufnr = 0 })[1]
        return c and c.config.ide_database == first and not c:is_stopped()
    end, "clangd did not adopt the new build")
    local main_client = vim.lsp.get_clients({ name = "clangd", bufnr = 0 })[1]
    assert(vim.fn.maparg("<leader>cU", "n"):lower():find("testfailed", 1, true))
    state.write(other, "profile", { dir = first, target = "wrong" })
    vim.cmd("ProjectSelect " .. vim.fn.fnameescape(other))
    vim.cmd("edit main.cpp")
    assert(p.current() == other and not p.profile(other).dir)
    vim.cmd("DebugProfile entry")
    assert(not require("nvimgdb").apps[api.nvim_get_current_tabpage()], "Launched another project's debug profile")
    assert(p.build_dir(other) == second and p.database_dir(other) == second)
    assert(p.command({ "clangd" }, other)[2] == "--compile-commands-dir=" .. second)
    wait(function()
        local client = vim.lsp.get_clients({ name = "clangd", bufnr = 0 })[1]
        return client and client.initialized and client.root_dir == other
    end, "Missing independent clangd client")
    vim.fn.maparg("<leader>cb", "n", false, true).callback()
    assert(tasks.active(other).argv[3] == second)
    wait(function() return not tasks.active(other) end, "Build timed out")
    assert(vim.fn.executable(second .. "/example") == 1 and vim.fn.executable(first .. "/example") == 0)
    local before = vim.lsp.get_clients({ name = "clangd", bufnr = 0 })[1]
    vim.cmd("CppBuildDir build/Debug")
    vim.cmd("ProjectProfile build/Debug")
    assert(state.read(other, "profile").dir == second)
    local function reload()
        vim.cmd("ProjectReload")
        local job = assert(tasks.active(other))
        wait(function() return not tasks.active(other) end, "CMake reconfiguration timed out")
        assert(job.status == "Succeeded")
    end
    reload()
    assert(not before:is_stopped(), "Identical compilation database restarted clangd")
    vim.fn.writefile({ "target_compile_definitions(example PRIVATE CACHE_TEST=1)" }, other .. "/CMakeLists.txt", "a")
    reload()
    wait(function()
        local c = vim.lsp.get_clients({ name = "clangd", bufnr = 0 })[1]
        return c and c ~= before and not c:is_stopped() and c.root_dir == other
    end, "Changed compile flags did not reconnect clangd")
    vim.cmd("ProjectTarget example")
    vim.cmd("ProjectArgs test")
    vim.cmd("CppBuildDir " .. vim.fn.fnameescape(first))
    assert(p.database_dir(other) == second and p.profile(other).args[1] == "test")
    -- Replacing a cache after profile selection must invalidate the build.
    vim.fn.writefile({ "CMAKE_HOME_DIRECTORY:INTERNAL=" .. root }, second .. "/CMakeCache.txt")
    assert(not p.build_dir(other) and not p.database_dir(other))
    vim.cmd("ProjectBuild")
    assert(not tasks.active(other))
    vim.cmd("TaskRepeat")
    assert(not tasks.active(other))
    assert(not main_client:is_stopped(), "Restart affected another project")
end

local function lifecycle(root, wait)
    local p = require("ide.project.workspace")
    local dir = root .. "/lifecycle"
    vim.fn.mkdir(dir .. "/lib", "p")
    vim.fn.writefile({ "project(lifecycle)" }, dir .. "/CMakeLists.txt")
    vim.fn.writefile({ "add_library(example example.cpp)" }, dir .. "/lib/CMakeLists.txt")
    vim.fn.writefile({ "int value = 1;" }, dir .. "/lib/example.cpp")
    vim.fn.writefile({ "int source = 2;" }, dir .. "/source.cpp")
    assert(p.root(dir .. "/lib/example.cpp") == dir)
    local nested = dir .. "/lib/example.cpp"
    vim.fn.writefile({ "project(nested)" }, dir .. "/lib/CMakeLists.txt")
    assert(p.root(nested) == dir .. "/lib", "Ignored a new nested project declaration")
    vim.fn.delete(dir .. "/lib/CMakeLists.txt")
    assert(p.root(nested) == dir)
    vim.fn.writefile({ "-std=c++17" }, dir .. "/lib/compile_flags.txt")
    assert(p.root(nested) == dir .. "/lib", "Ignored a new root marker")
    vim.fn.delete(dir .. "/lib/compile_flags.txt")
    assert(p.root(nested) == dir)
    vim.cmd("ProjectSelect " .. vim.fn.fnameescape(dir))
    local path = vim.env.PATH
    local exe = vim.fn.exepath("clangd")
    -- Only the first invocation exits abnormally. No signals to external processes.
    vim.fn.writefile(
        { "#!/bin/sh", "if [ ! -f crashed ]; then touch crashed; sleep 0.15; exit 2; fi", 'exec "' .. exe .. '" "$@"' },
        dir .. "/clangd"
    )
    vim.fn.setfperm(dir .. "/clangd", "rwx------")
    vim.env.PATH = dir .. ":" .. path
    vim.cmd.edit(dir .. "/source.cpp")
    local function attached()
        local client = vim.lsp.get_clients({ name = "clangd", bufnr = 0 })[1]
        if client and client.root_dir == dir and not client:is_stopped() then return client end
    end
    wait(attached, "clangd did not recover after abnormal exit")
    vim.env.PATH = path
    assert(vim.fn.filereadable(dir .. "/crashed") == 1)
    local first = attached()
    local ns = vim.lsp.diagnostic.get_namespace(first.id)
    assert(vim.diagnostic.config(nil, ns).update_in_insert, "clangd defers diagnostics until InsertLeave")
    local function errors() return #vim.diagnostic.get(0, { namespace = ns, severity = vim.diagnostic.severity.ERROR }) end
    vim.fn.setline(1, "int source = unknown_probe_identifier;")
    wait(function() return errors() > 0 end, "Missing clangd error after an unsaved edit")
    local publish = first.handlers["textDocument/publishDiagnostics"]
    local report = { uri = vim.uri_from_bufnr(0), version = 0, diagnostics = {} }
    publish(nil, report, { client_id = first.id })
    assert(errors() > 0, "An older report cleared the current error")
    vim.fn.setline(1, "int source = 2;")
    wait(function() return errors() == 0 end, "clangd error persisted after an unsaved fix")

    local function symbols()
        local data
        require("ide.cpp.symbols").with_index(function(value) data = value end)
        wait(function() return data end, "Symbol index timed out")
        return data
    end
    local module = require("ide.cpp.symbols")
    local initial = module.stats()
    local results = {}
    local requests = 0
    local monitor = api.nvim_create_autocmd("LspRequest", {
        callback = function(e)
            local req = e.data.request
            if req.method == "textDocument/documentSymbol" and req.type == "pending" then requests = requests + 1 end
        end,
    })
    for _ = 1, 8 do
        module.with_index(function(data) results[#results + 1] = data end)
    end
    wait(function() return #results == 8 end, "Merged symbol requests lost a callback")
    api.nvim_del_autocmd(monitor)
    assert(requests == 1 and module.stats().joined - initial.joined == 7, "Duplicate documentSymbol requests")
    local original = symbols()
    assert(original == results[1] and original == results[8])
    vim.cmd("edit lib/example.cpp")
    wait(attached, "No server for subdirectory")
    assert(attached() == first)
    assert(symbols() ~= original)
    vim.cmd.edit(dir .. "/source.cpp")
    assert(symbols() == original, "Switching buffers evicted the symbol index")
    local stale = false
    vim.fn.setline(1, "int source = 0;")
    module.with_index(function() stale = true end)
    vim.fn.setline(1, "int source = 3;")
    assert(symbols() ~= original, "Reused an index after editing")
    assert(not stale, "An obsolete request triggered a callback")
    vim.fn.setline(1, "int source = 4;")
    module.with_index(function() stale = true end)
    api.nvim_win_set_cursor(0, { 1, 3 })
    local current
    module.with_index(function(data) current = data end, true)
    assert(current and not stale, "Symbol lookup used a stale cursor position")
    -- Delay the reply deterministically. A pending operator must not execute
    -- after timeout, while a simultaneous asynchronous lookup still completes.
    local request, reply = first.request
    first.request = function(self, method, params, handler, buf)
        if method ~= "textDocument/documentSymbol" then return request(self, method, params, handler, buf) end
        reply = handler
        return true
    end
    vim.fn.setline(1, "int source = 5;")
    local async
    module.with_index(function() async = true end)
    module.with_index(function() stale = true end, true)
    first.request = request
    assert(reply and not async and not stale)
    reply(nil, {})
    assert(async and not stale, "Timed-out operator executed after a late response")
    vim.cmd.write()
    vim.cmd("IDEStats")
    assert(vim.fn.search("Active clangd") > 0)
    vim.cmd.close()
    if vim.fn.filereadable("/usr/include/stdio.h") == 1 then
        vim.cmd("edit /usr/include/stdio.h")
        wait(attached, "System header did not reuse originating project")
        assert(attached() == first)
        vim.cmd.bwipeout()
    end
    vim.g.clangd_idle_ms = 400
    vim.cmd.enew()
    vim.cmd("bwipeout " .. vim.fn.bufnr(dir .. "/lib/example.cpp"))
    vim.cmd("bwipeout " .. vim.fn.bufnr(dir .. "/source.cpp"))
    vim.wait(60)
    vim.cmd.edit(dir .. "/source.cpp")
    wait(attached, "Reattach failed")
    vim.wait(450)
    assert(attached() == first, "Reclaimed an in-use server")
    vim.cmd.bwipeout()
    wait(function() return not vim.lsp.get_client_by_id(first.id) end, "Idle clangd was not reclaimed")
    vim.g.clangd_idle_ms = nil
    vim.cmd.edit(dir .. "/source.cpp")
    wait(attached, "No client after idle reclamation")
    attached():stop(true)
    vim.wait(1300)
    assert(not attached(), "User-requested stop was undone")
    vim.cmd("CppRestart")
    wait(attached, "Explicit recovery failed")
    vim.cmd.tabclose()
end

local function check()
    local root = vim.env.IDE_TEST_ROOT
    assert(vim.fn.getcwd() == root and vim.startswith(vim.fn.stdpath("state"), root .. "/"))
    if package.loaded.persistence then require("persistence").stop() end
    local function check_keys()
        for _, key in ipairs({ "<F5>", "<F9>" }) do
            for _, mode in ipairs({ "n", "t" }) do
                assert(vim.tbl_isempty(vim.fn.maparg(key, mode, false, true)), key .. " still mapped in " .. mode)
            end
        end
    end
    assert(package.loaded["config.keymaps"])
    -- The file from the command line receives its local mappings before VeryLazy.
    assert(vim.fn.maparg("<leader>cO", "n", false, true).buffer == 1, "Missing C++ call-site mapping")
    assert(vim.fn.maparg("af", "o", false, true).buffer == 1, "Missing function text object")
    assert(vim.fn.exists(":ClangdSwitchSourceHeader") == 2)
    vim.cmd("IDEStats")
    assert(vim.fn.search("Active clangd") > 0)
    vim.cmd.close()
    local notify, warning = vim.notify
    vim.notify = function(message, level)
        if level == vim.log.levels.WARN then warning = message end
    end
    vim.cmd("DebugProfile entry")
    vim.notify = notify
    assert(warning and warning:find("No saved debug profile", 1, true), "Missing profile did not warn")
    for _, module in ipairs({ "ide.project.build", "ide.project.tests", "ide.gdb", "nvimgdb" }) do
        assert(not package.loaded[module], "Unexpected eager load of " .. module)
    end
    check_keys()
    local function wait(fn, message) assert(vim.wait(5000, fn, 15), message) end
    local source, tab = api.nvim_get_current_buf(), api.nvim_get_current_tabpage()
    local function start(cmd)
        vim.cmd(cmd)
        local app = assert(require("nvimgdb").apps[tab])
        wait(
            function()
                return app:get_parser():is_paused() and api.nvim_get_current_buf() == source and vim.fn.line(".") == 2
            end,
            "GDB failed to stop in main"
        )
        check_keys()
        api.nvim_buf_call(app.client:get_client_buf(), check_keys)
        assert(vim.fn.maparg("<leader>dg", "n", false, true).callback)
        assert(vim.fn.maparg("<leader>dm", "n", false, true).callback)
        return app
    end
    local function stopped()
        wait(function() return not require("nvimgdb").apps[tab] end, "GDB did not exit")
        vim.wait(100)
        check_keys()
    end
    local function dirty()
        local buf = api.nvim_get_current_buf()
        api.nvim_buf_set_lines(buf, 0, 0, false, { "// retain this edit" })
        return function()
            assert(api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified, "Lost modified buffer")
            assert(api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "// retain this edit")
        end
    end
    -- Exercise the first lazy-loaded mapping and the native manual launch path.
    api.nvim_feedkeys(vim.keycode("<Space>dd./driver<CR>"), "mx", false)
    local manual = assert(require("nvimgdb").apps[tab], "Space d d did not start GDB")
    wait(
        function() return manual:get_parser():is_paused() and api.nvim_get_current_win() == manual.client.win end,
        "Manual launch did not wait in the GDB console"
    )
    vim.cmd("Gdb start")
    wait(
        function() return api.nvim_get_current_buf() == source and vim.fn.maparg("n", "n") == "<Cmd>GdbNext<CR>" end,
        "Space d d did not enable single-key mode"
    )
    vim.fn.maparg("<Esc>", "n", false, true).callback()
    assert(not vim.t.gdb_single_keys)
    vim.fn.maparg("<leader>dg", "n", false, true).callback()
    assert(vim.t.gdb_single_keys and vim.wo.winbar:find("GDB"))
    vim.cmd("GdbDebugStop")
    stopped()
    -- A program's working directory can differ from the source project.
    local run_dir = root .. "/run"
    vim.fn.mkdir(run_dir, "p")
    vim.cmd.lcd(run_dir)
    local app = start("GdbLaunch! ../driver")
    assert(app.ide_root == root and app.ide_launch.cwd == run_dir, "Launch lost the project or the working directory")
    local input = vim.ui.input
    vim.ui.input = function(_, cb) cb("7 % 2 == 1") end
    vim.fn.maparg("<leader>df", "n", false, true).callback()
    vim.ui.input = input
    assert(app._last_command:find("7 % 2 == 1", 1, true))
    vim.wait(250)
    local state = require("ide.state")
    vim.cmd("DebugSave entry")
    wait(function() return state.read(root, "debug").entry end, "DebugSave failed")
    local entry = state.read(root, "debug").entry
    assert(entry.launch.program == root .. "/driver" and #entry.points == 1, vim.inspect(entry))
    local preserved = dirty()
    vim.cmd("Gdb quit")
    stopped()
    preserved()
    vim.cmd("edit!")
    vim.cmd.lcd(root)
    start("GdbStart gdb -q -ex start --args ./driver abc")
    assert(not vim.t.gdb_single_keys, "Direct GdbStart inherited single-key mode")
    vim.cmd("DebugSave manual")
    wait(function() return state.read(root, "debug").manual end, "Manual DebugSave failed")
    assert(not state.read(root, "debug").manual.launch, "Manual GDB session inherited stale launch data")
    vim.fn.maparg("<leader>dv", "n", false, true).callback()
    vim.cmd("Gdb quit")
    vim.cmd("tabnew")
    local other = api.nvim_get_current_tabpage()
    preserved = dirty()
    stopped()
    preserved()
    assert(api.nvim_get_current_tabpage() == other, "Cleanup stole focus")
    local splits = vim.tbl_filter(
        function(w) return api.nvim_win_get_config(w).relative == "" end,
        api.nvim_tabpage_list_wins(tab)
    )
    assert(#splits == 1, "Stale debug splits " .. vim.inspect(splits))
    api.nvim_set_current_tabpage(tab)
    local select, profiles = vim.ui.select
    vim.ui.select = function(items) profiles = items end
    vim.cmd("DebugProfile")
    vim.ui.select = select
    assert(vim.deep_equal(profiles, { "entry", "manual" }), vim.inspect(profiles))
    app = start("DebugProfile entry")
    assert(app.ide_root == root and app.ide_launch.cwd == run_dir, "Profile relaunched under the wrong root")
    assert(vim.t.gdb_single_keys, "Saved launch did not enable single-key mode")
    preserved = dirty()
    app:get_win().buffers[source] = true -- Simulate a source opened while stepping.
    vim.cmd("GdbDebugStop")
    stopped()
    preserved()
    vim.cmd("edit!")
    projects(root, wait)
    lifecycle(root, wait)
end

api.nvim_create_autocmd("User", {
    pattern = "VeryLazy",
    once = true,
    callback = function()
        vim.schedule(function()
            local ok, err = xpcall(check, debug.traceback)
            vim.fn.writefile(vim.split(ok and "passed" or err, "\n"), vim.env.IDE_TEST_ROOT .. "/result")
            vim.cmd(ok and "qa!" or "cquit!")
        end)
    end,
})
