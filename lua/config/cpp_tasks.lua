-- Reuse CMake's file API so custom output names and subdirectories work.
local M = {}
local project = require("config.cpp_project")
local api = vim.api
local failed = {}
local tasks = require("ide.tasks")

local function warn(text)
    vim.notify(text, vim.log.levels.WARN, { title = "C++" })
end

local function read_json(path)
    if not path or vim.fn.filereadable(path) ~= 1 then return end
    local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), "\n"))
    if ok then return data end
end

local function context()
    local file = api.nvim_buf_get_name(0)
    local root = project.current()
    local dir = project.build(root)
    if not dir then return warn("请先用 :CMakeGenerate 生成构建目录") end
    return { file = file, root = root, dir = dir, tab = api.nvim_get_current_tabpage() }
end

local function targets(ctx, only_source)
    local reply = ctx.dir .. "/.cmake/api/v1/reply/"
    local models = vim.fn.globpath(reply, "codemodel-v2-*.json", false, true)
    local model = read_json(models[1])
    if not model then return {} end
    local result = {}
    for _, cfg in ipairs(model.configurations) do
        for _, entry in ipairs(cfg.targets) do
            local data = read_json(reply .. entry.jsonFile)
            if data and data.type == "EXECUTABLE" and data.artifacts and data.artifacts[1] then
                local match = not only_source
                for _, src in ipairs(data.sources or {}) do
                    if match then break end
                    local path = vim.fs.abspath(src.path:sub(1, 1) == "/" and src.path or model.paths.source .. "/" .. src.path)
                    match = path == ctx.file
                end
                if match then
                    local path = data.artifacts[1].path
                    table.insert(result, {
                        name = entry.name, config = cfg.name,
                        file = path:sub(1, 1) == "/" and path or ctx.dir .. "/" .. path,
                    })
                end
            end
        end
    end
    return result
end

local function choose(ctx, test, callback)
    local list = targets(ctx, test)
    if #list == 0 then
        return warn(test and "未找到包含当前文件的可执行目标，请检查 CMake 的测试选项并重新生成"
            or "找不到 CMake 可执行目标，请先执行 :CMakeGenerate")
    end
    local profile = project.profile(ctx.root)
    if not test and profile.target then
        for _, target in ipairs(list) do
            if target.name == profile.target and target.config == profile.config then return callback(target, profile.args or {}) end
        end
        return warn("启动目标已失效，执行 :ProjectTarget 重新选择")
    end
    local cm = not profile.dir and require("cmake-tools")
    if not test and cm and tostring(cm.get_build_directory()) == ctx.dir then
        local selected = cm.get_launch_target_path()
        for _, target in ipairs(list) do
            if target.file == selected then
                return callback(target, cm.get_launch_args() or {})
            end
        end
    end
    if #list == 1 then return callback(list[1], {}) end
    vim.ui.select(list, {
        prompt = "CMake · 选择可执行目标",
        format_item = function(t) return t.name .. "  " .. t.config end,
    }, function(t)
        if t then callback(t, {}) end
    end)
end

local run = tasks.run

local function build(ctx, target, callback)
    for _, b in ipairs(vim.fn.getbufinfo({ bufmodified = 1 })) do
        if vim.startswith(b.name, ctx.root .. "/") and (vim.bo[b.bufnr].filetype == "cpp"
            or vim.bo[b.bufnr].filetype == "c" or vim.bo[b.bufnr].filetype == "cmake") then
            return warn("请先保存 " .. b.name)
        end
    end
    local argv = { "cmake", "--build", ctx.dir, "--target", target.name }
    if target.config ~= "" then vim.list_extend(argv, { "--config", target.config }) end
    run(ctx, argv, function(ok)
        if not ok then return end
        if ctx.tab ~= api.nvim_get_current_tabpage() or project.current() ~= ctx.root or project.build(ctx.root) ~= ctx.dir then
            return warn("工程、配置或标签页已切换，取消自动启动")
        end
        callback()
    end)
end

local function gdb(ctx, target, args)
    require("lazy").load({ plugins = { "nvim-gdb" } })
    require("config.gdb").debug(target.file, args, ctx.root, target.stop)
end

function M.debug()
    local ctx = context()
    if not ctx then return end
    choose(ctx, false, function(target, args)
        build(ctx, target, function() gdb(ctx, target, args) end)
    end)
end

local function current_test(range)
    -- clangd's TestBody symbol spans the original macro and its full body.
    local lines = api.nvim_buf_get_text(0, range[1], range[2], range[3], range[4], {})
    local text = table.concat(lines, "\n")
    -- Preserve line breaks for the temporary GDB breakpoint.
    text = text:gsub("//[^\n]*", ""):gsub("/%*.-%*/", function(comment)
        return (comment:gsub("[^\n]", " "))
    end)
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
    if not filter then return warn("请将光标放在 GoogleTest 用例内") end
    local ctx = context()
    if not ctx then return end
    choose(ctx, true, function(target)
        target.stop = { file = ctx.file, line = line }
        local args = { "--gtest_filter=" .. filter, "--gtest_color=no" }
        build(ctx, target, function()
            if debug then return gdb(ctx, target, args) end
            run(ctx, vim.list_extend({ target.file }, args), function(ok, output)
                if not ok then
                    failed[ctx.dir] = { target = target, args = args }
                elseif not output:find("%[%s*PASSED%s*%]%s+[1-9]") then
                    warn("没有通过的用例，请检查过滤器或用例是否被跳过")
                else
                    vim.notify("GoogleTest 通过 · " .. filter)
                end
            end)
        end)
    end)
end

function M.test(debug)
    require("config.cpp_symbols").enclosing(true, function(range)
        run_test(debug, range)
    end)
end

function M.debug_failed()
    local ctx = context()
    if not ctx then return end
    local last = failed[ctx.dir]
    if not last then return warn("本次会话没有单独运行失败的 GoogleTest") end
    build(ctx, last.target, function() gdb(ctx, last.target, last.args) end)
end

function M.retest()
    local ctx = context()
    if not ctx then return end
    if vim.fn.getfsize(ctx.dir .. "/Testing/Temporary/LastTestsFailed.log") <= 0 then
        return warn("没有可重跑的 CTest 失败记录")
    end
    run(ctx, { "ctest", "--test-dir", ctx.dir, "--rerun-failed", "--output-on-failure" }, function(ok)
        if ok then vim.notify("CTest 重跑通过") end
    end)
end

-- Separate Debug tree. No changes to the active build or clangd's compile flags.
function M.sanitize(options)
    local ctx = context()
    if not ctx then return end
    choose(ctx, false, function(target)
        local dir = ctx.dir .. "/asan-ubsan"
        local flags = "-fsanitize=address,undefined -fno-omit-frame-pointer"
        local argv = { "cmake", "-S", ctx.root, "-B", dir, "-DCMAKE_BUILD_TYPE=Debug",
            "-DCMAKE_C_FLAGS=" .. flags, "-DCMAKE_CXX_FLAGS=" .. flags }
        -- Keep compiler and local dependency paths, without copying optimized flags.
        for _, line in ipairs(vim.fn.readfile(ctx.dir .. "/CMakeCache.txt")) do
            local key, kind, value = line:match("^([%w_]+):(%w+)=(.+)$")
            if key and (key == "CMAKE_CXX_COMPILER" or key == "CMAKE_C_COMPILER"
                or key == "CMAKE_TOOLCHAIN_FILE" or key == "CMAKE_PREFIX_PATH"
                or key == "BUILD_TESTING" or (kind == "PATH" and key:match("_SOURCE_DIR$"))) then
                table.insert(argv, "-D" .. key .. "=" .. value)
            end
        end
        for _, arg in ipairs(options) do
            if not arg:match("^%-D[^=]+=") then return warn("附加配置请使用 -D名称=值") end
            table.insert(argv, arg)
        end
        run(ctx, argv, function(ok)
            if not ok then return end
            run(ctx, { "cmake", "--build", dir, "--config", "Debug", "--target", target.name }, function(built)
                if built then vim.notify("ASan + UBSan · " .. target.name .. " · " .. dir) end
            end)
        end)
    end)
end

M.context, M.targets, M.choose, M.build = context, targets, choose, build
return M
