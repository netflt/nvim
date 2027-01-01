-- CTest owns fixtures, environment, working directories and test selection.
local M = {}
local api = vim.api
local build = require("ide.project.build")
local tasks = require("ide.tasks")
local state = require("ide.state")
local panels, pending = {}, {}
local render

local function current(ctx)
    return require("ide.project.workspace").build_dir(ctx.root) == ctx.dir
        and build.configuration(ctx.root, ctx.dir) == ctx.config
end

-- Queue only reports still being parsed. Apply them in execution order, including
-- disjoint filtered runs, even if the Python processes finish out of order.
local function report(ctx, file, script)
    if vim.fn.executable("python3") == 0 then
        vim.fn.delete(file)
        return vim.notify_once(
            "Install python3 for test status updates. See :TaskLog for CTest output.",
            vim.log.levels.WARN
        )
    end
    local key = ctx.results
    local queue = pending[key] or {}
    pending[key] = queue
    local item = {}
    table.insert(queue, item)
    local function finish(res)
        vim.fn.delete(file)
        item.result = res
        while queue[1] and queue[1].result do
            local entry = table.remove(queue, 1).result
            local ok, data = pcall(vim.json.decode, entry.stdout or "")
            if entry.code == 0 and ok and type(data) == "table" then
                local results = state.read(key, "results")
                for name, row in pairs(data) do
                    results[name] = row
                end
                state.write(key, "results", results)
                for _, panel in pairs(panels) do
                    if panel.results == key then render(panel) end
                end
            else
                vim.notify("Could not read the CTest report · " .. (entry.stderr or ""), vim.log.levels.WARN)
            end
        end
        if #queue == 0 then pending[key] = nil end
    end
    local ok, err = pcall(
        vim.system,
        { "python3", "-c", script, file },
        { text = true, timeout = 15000 },
        vim.schedule_wrap(finish)
    )
    if not ok then finish({ code = 1, stderr = tostring(err) }) end
end

local function warn(s) vim.notify(s, vim.log.levels.WARN) end

render = function(ctx)
    if not ctx.buf or not api.nvim_buf_is_loaded(ctx.buf) then return end
    local result = state.read(ctx.results, "results")
    local lines = {
        "CTest  ·  " .. ctx.dir .. (ctx.config and "  ·  " .. ctx.config or ""),
        "Enter Run   a Run all   f Rerun failed   l Log   q Close",
        "",
    }
    ctx.rows = {}
    for _, test in ipairs(ctx.tests) do
        local labels = {}
        for _, prop in ipairs(test.properties or {}) do
            if prop.name == "LABELS" then labels = prop.value end
        end
        local last = result[test.name]
        local status = last and ("%s %.3fs"):format(last.status, last.time) or "—"
        lines[#lines + 1] = ("%-16s %-22s %s"):format(status, table.concat(labels, ","), test.name)
        ctx.rows[#lines] = test.name
    end
    vim.bo[ctx.buf].modifiable = true
    api.nvim_buf_set_lines(ctx.buf, 0, -1, false, lines)
    vim.bo[ctx.buf].modifiable = false
end

local function run(ctx, args)
    if not current(ctx) then return warn("The build profile changed. Reopen :TestExplorer.") end
    local file = vim.fn.tempname() .. ".xml"
    local argv = { "ctest", "--test-dir", ctx.dir, "--no-tests=error", "--output-on-failure", "--output-junit", file }
    build.config_args(ctx, argv, "-C")
    vim.list_extend(argv, args)
    local dir, config, results = ctx.dir, ctx.config, ctx.results
    tasks.run(ctx, argv, function()
        if vim.fn.filereadable(file) == 0 then return end
        -- Let the standard XML parser deal with escaped test names and multiline failures.
        local script = [[
import json,sys,xml.etree.ElementTree as ET
def status(t):
    if t.find("failure") is not None or t.find("error") is not None:
        return "failed"
    if t.get("status") == "disabled":
        return "disabled"
    skipped = t.find("skipped")
    if t.get("status") == "notrun":
        # CTest also emits <skipped> for a missing executable or fixture.
        if skipped is None or not skipped.get("message", "").startswith("SKIP_"):
            return "notrun"
    return "skipped" if skipped is not None else "passed"

print(json.dumps({t.get("name"):dict(status=status(t), time=float(t.get("time",0)))
                  for t in ET.parse(sys.argv[1]).iter("testcase")}))
]]
        report(ctx, file, script)
    end, {
        name = "CTest " .. table.concat(args, " "),
        repeat_task = function()
            local next_ctx = build.context()
            if not next_ctx or next_ctx.dir ~= dir or next_ctx.config ~= config then
                return warn("The build profile changed.")
            end
            next_ctx.results = results
            run(next_ctx, args)
        end,
    })
end

function M.command(cmd, o)
    local ctx = build.context()
    if not ctx then return end
    if vim.fn.filereadable(ctx.dir .. "/CTestTestfile.cmake") == 0 then
        return warn("CTest is unavailable for this build. Select a profile with BUILD_TESTING enabled.")
    end
    ctx.results = ctx.config and (ctx.dir .. "/.cmake/config/" .. ctx.config) or ctx.dir
    local filter = o.args == "" and {} or { "-L", o.args }
    if cmd == "TestAll" then return run(ctx, filter) end
    local function failed()
        if vim.fn.getfsize(ctx.dir .. "/Testing/Temporary/LastTestsFailed.log") <= 0 then
            return warn("No failed tests to rerun.")
        end
        run(ctx, { "--rerun-failed" })
    end
    if cmd == "TestFailed" then return failed() end
    local argv = vim.list_extend({ "ctest", "--test-dir", ctx.dir, "--show-only=json-v1" }, filter)
    build.config_args(ctx, argv, "-C")
    tasks.run(ctx, argv, function(ok, output, truncated)
        if not ok then return end
        if truncated then return warn("The test list is too large. Filter it with :TestExplorer <label>.") end
        local parsed, model = pcall(vim.json.decode, output)
        if not parsed or not model.tests then
            return warn("Could not read the list of tests from CTest. See :TaskLog.")
        end
        if #model.tests == 0 then return warn("No matching tests found.") end
        if ctx.tab ~= api.nvim_get_current_tabpage() or require("ide.project.workspace").current() ~= ctx.root then
            return
        end
        if not current(ctx) then return warn("The build profile changed. Reopen :TestExplorer.") end
        vim.cmd("botright 14new")
        ctx.tests, ctx.buf = model.tests, api.nvim_get_current_buf()
        vim.bo.buftype, vim.bo.bufhidden, vim.bo.swapfile = "nofile", "wipe", false
        vim.b.ide_root = ctx.root
        panels[ctx.buf] = ctx
        api.nvim_create_autocmd(
            "BufWipeout",
            { buffer = ctx.buf, once = true, callback = function() panels[ctx.buf] = nil end }
        )
        local function map(lhs, fn) vim.keymap.set("n", lhs, fn, { buffer = ctx.buf }) end
        map("q", "<cmd>close<cr>")
        map("a", function() run(ctx, filter) end)
        map("f", failed)
        map("l", "<cmd>TaskLog<cr>")
        map("<CR>", function()
            local name = ctx.rows[vim.fn.line(".")]
            if name then run(ctx, { "-R", "^" .. vim.fn.escape(name, "\\.^$*+?()|{}[]") .. "$" }) end
        end)
        render(ctx)
        api.nvim_win_set_cursor(0, { 4, 0 })
    end, { name = "CTest · Discover tests", stdout_only = true })
end

-- GoogleTest cases can also run directly in the executable under GDB.
local failed = {}
local function warn_gtest(text) vim.notify(text, vim.log.levels.WARN, { title = "C++" }) end

local function current_test(range)
    -- clangd's TestBody symbol spans the original macro and its full body.
    local lines = api.nvim_buf_get_text(0, range[1], range[2], range[3], range[4], {})
    local text = table.concat(lines, "\n")
    -- Preserve line breaks for the temporary GDB breakpoint.
    text = text:gsub("//[^\n]*", ""):gsub("/%*.-%*/", function(comment) return (comment:gsub("[^\n]", " ")) end)
    local kind, suite, name, body = text:match("^%s*([%u_]+)%s*%(%s*([%w_]+)%s*,%s*([%w_]+)%s*%)%s*{%s*()")
    if not body then return end
    local _, skipped = text:sub(1, body - 1):gsub("\n", "")
    local entry = range[1] + skipped + 1
    if kind == "TEST" or kind == "TEST_F" then return suite .. "." .. name, entry end
    if kind == "TEST_P" then return "*/" .. suite .. "." .. name .. "/*", entry end
    if kind == "TYPED_TEST" then return suite .. "/*." .. name, entry end
    if kind == "TYPED_TEST_P" then return "*/" .. suite .. "/*." .. name, entry end
end

local function run_test(debug, range)
    local filter, line = current_test(range)
    if not filter then return warn_gtest("Place the cursor inside a GoogleTest case.") end
    local ctx = build.context()
    if not ctx then return end
    build.choose(ctx, true, function(target)
        target.stop = { file = ctx.file, line = line }
        local args = { "--gtest_filter=" .. filter, "--gtest_color=no" }
        build.run(ctx, target, function()
            if debug then return build.launch_debugger(ctx, target, args) end
            tasks.run(ctx, vim.list_extend({ target.file }, args), function(ok, output)
                if not ok then
                    failed[ctx.dir] = { target = target, args = args }
                elseif not output:find("%[%s*PASSED%s*%]%s+[1-9]") then
                    warn_gtest("No tests passed. Check the filter and look for skipped tests.")
                else
                    vim.notify("GoogleTest passed · " .. filter)
                end
            end)
        end)
    end)
end

function M.test(debug)
    require("ide.cpp.symbols").enclosing(true, function(range) run_test(debug, range) end)
end

function M.debug_failed()
    local ctx = build.context()
    if not ctx then return end
    local last = failed[ctx.dir]
    if not last then return warn_gtest("No individual GoogleTest failures recorded for this build in this session.") end
    build.run(ctx, last.target, function() build.launch_debugger(ctx, last.target, last.args) end)
end

return M
