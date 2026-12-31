-- CTest owns fixtures, environment, working directories and test selection.
local M = {}
local api = vim.api
local cpp = require("config.cpp_tasks")
local tasks = require("ide.tasks")
local state = require("ide.state")

local function warn(s) vim.notify(s, vim.log.levels.WARN) end

local function render(ctx)
    if not ctx.buf or not api.nvim_buf_is_loaded(ctx.buf) then return end
    local result = state.read(ctx.dir, "results")
    local lines = { "CTest  ·  " .. ctx.dir, "Enter 运行   a 全部   f 失败   l 日志   q 关闭", "" }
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
    if require("config.cpp_project").build(ctx.root) ~= ctx.dir then return warn("配置已切换，请重新打开测试列表") end
    local file = vim.fn.tempname() .. ".xml"
    local argv = { "ctest", "--test-dir", ctx.dir, "--no-tests=error", "--output-on-failure", "--output-junit", file }
    vim.list_extend(argv, args)
    tasks.run(ctx, argv, function()
        if vim.fn.filereadable(file) == 0 then return end
        -- Let the standard XML parser deal with escaped test names and multiline failures.
        local script = [[
import json,sys,xml.etree.ElementTree as ET
print(json.dumps({t.get("name"):dict(
 status="skipped" if t.find("skipped") is not None else
 "failed" if t.find("failure") is not None or t.find("error") is not None else "passed",
 time=float(t.get("time",0))) for t in ET.parse(sys.argv[1]).iter("testcase")}))
]]
        vim.system({ "python3", "-c", script, file }, { text = true }, vim.schedule_wrap(function(res)
            vim.fn.delete(file)
            if res.code ~= 0 then return warn("无法读取 CTest 报告 · " .. res.stderr) end
            local results = state.read(ctx.dir, "results")
            for name, row in pairs(vim.json.decode(res.stdout)) do results[name] = row end
            state.write(ctx.dir, "results", results)
            render(ctx)
        end))
    end, { name = "CTest " .. table.concat(args, " ") })
end

function M.command(cmd, o)
    local ctx = cpp.context()
    if not ctx then return end
    if vim.fn.filereadable(ctx.dir .. "/CTestTestfile.cmake") == 0 then
        return warn("当前配置未生成 CTest 测试，请切换到启用 BUILD_TESTING 的目录")
    end
    local filter = o.args == "" and {} or { "-L", o.args }
    if cmd == "TestAll" then return run(ctx, filter) end
    local function failed()
        if vim.fn.getfsize(ctx.dir .. "/Testing/Temporary/LastTestsFailed.log") <= 0 then return warn("没有失败记录") end
        run(ctx, { "--rerun-failed" })
    end
    if cmd == "TestFailed" then return failed() end
    local argv = vim.list_extend({ "ctest", "--test-dir", ctx.dir, "--show-only=json-v1" }, filter)
    tasks.run(ctx, argv, function(ok, output, truncated)
        if not ok then return end
        if truncated then return warn("测试清单过大，请用 :TestExplorer 标签 限定范围") end
        local parsed, model = pcall(vim.json.decode, output)
        if not parsed or not model.tests then return warn("无法读取 CTest 清单，请查看 :TaskLog") end
        if #model.tests == 0 then return warn("没有匹配的测试") end
        if ctx.tab ~= api.nvim_get_current_tabpage() or require("config.cpp_project").current() ~= ctx.root then return end
        vim.cmd("botright 14new")
        ctx.tests, ctx.buf = model.tests, api.nvim_get_current_buf()
        vim.bo.buftype, vim.bo.bufhidden, vim.bo.swapfile = "nofile", "wipe", false
        vim.b.ide_root = ctx.root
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
    end, { name = "CTest · 列举测试" })
end

return M
