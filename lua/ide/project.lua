local M = {}
local p = require("config.cpp_project")
local cpp = require("config.cpp_tasks")
local tasks = require("ide.tasks")
local state = require("ide.state")
local api = vim.api

local function warn(msg) vim.notify(msg, vim.log.levels.WARN) end

local function cache(dir)
    local values = {}
    if dir and vim.fn.filereadable(dir .. "/CMakeCache.txt") == 1 then
        for _, line in ipairs(vim.fn.readfile(dir .. "/CMakeCache.txt")) do
            local name, value = line:match("^(%w[%w_]*):%w+=(.*)$")
            if name then values[name] = value end
        end
    end
    return values
end

local function activate(root, dir)
    p.select(dir, root, true)
    if p.current() == root then vim.t.ide_root = root end
end

local function configure(root, dir, force, options, done)
    if tasks.active(root) then return warn("请等待任务完成或执行 :TaskStop") end
    if vim.fn.filereadable(root .. "/CMakeLists.txt") == 0 then return warn("当前目录缺少 CMakeLists.txt") end
    local c = cache(dir)
    if not c.CMAKE_HOME_DIRECTORY and not options then return warn("未找到有效 CMakeCache.txt · " .. dir) end
    if c.CMAKE_HOME_DIRECTORY and vim.uv.fs_realpath(c.CMAKE_HOME_DIRECTORY) ~= vim.uv.fs_realpath(root) then
        return warn("构建目录属于其他工程 · " .. c.CMAKE_HOME_DIRECTORY)
    end
    local function ready()
        return vim.fn.filereadable(dir .. "/compile_commands.json") == 1
            and vim.fn.globpath(dir .. "/.cmake/api/v1/reply", "codemodel-v2-*.json") ~= ""
    end
    local function loaded()
        if force or p.profile(root).dir ~= dir then activate(root, dir) end
        if done then done() end
    end
    if not force and ready() and (not done or c.CMAKE_BUILD_TYPE == "Debug") then return loaded() end
    local query = dir .. "/.cmake/api/v1/query"
    vim.fn.mkdir(query, "p")
    if vim.fn.filereadable(query .. "/codemodel-v2") == 0 then vim.fn.writefile({}, query .. "/codemodel-v2") end
    local argv = { "cmake", "-S", root, "-B", dir, "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" }
    vim.list_extend(argv, options or {})
    tasks.run({ root = root }, argv, function(ok)
        if not ok then return end
        if not ready() then return warn("缺少编译数据库或 CMake File API，保留原配置") end
        loaded()
    end)
end
M.configure = configure

local function profiles(root, path)
    if tasks.active(root) then return warn("请等待任务完成或执行 :TaskStop") end
    if path == "auto" then return activate(root, "") end
    if path ~= "" then
        local dir = vim.fs.normalize(path:sub(1, 1) == "/" and path or root .. "/" .. path)
        if path == "Debug" or path == "Release" or path == "RelWithDebInfo" then
            return configure(root, root .. "/build/" .. path, true, { "-DCMAKE_BUILD_TYPE=" .. path })
        end
        return configure(root, dir)
    end
    local list = {}
    local function add(dir)
        local c = cache(dir)
        if c.CMAKE_HOME_DIRECTORY and vim.uv.fs_realpath(c.CMAKE_HOME_DIRECTORY) == vim.uv.fs_realpath(root) then
            table.insert(list, { dir = dir, name = dir:sub(#root + 2) .. "  ·  " .. (c.CMAKE_BUILD_TYPE or "multi") })
        end
    end
    for _, base in ipairs({ root .. "/build", root .. "/out/build", root }) do
        if base ~= root then add(base) end
        for name, kind in vim.fs.dir(base) do
            if kind == "directory" and (base ~= root or name:match("^cmake%-build")) then add(base .. "/" .. name) end
        end
    end
    if #list == 0 then return warn("请先 :CMakeGenerate 或 :ProjectProfile Debug") end
    vim.ui.select(list, { prompt = "选择工程配置，必要时重新生成数据库", format_item = function(x) return x.name end },
        function(x) if x then configure(root, x.dir) end end)
end

local function select_target(ctx, name)
    local list = cpp.targets(ctx, false)
    local function select(t)
        if not t then return end
        if p.build(ctx.root) ~= ctx.dir then return warn("配置已切换") end
        local data = { dir = ctx.dir, target = t.name, config = t.config }
        if not p.profile(ctx.root).dir then p.select(ctx.dir, ctx.root, true) end
        local current = p.profile(ctx.root)
        current.target, current.config, current.args = t.name, t.config, nil
        state.write(ctx.root, "profile", data)
        vim.cmd.redrawstatus()
        vim.notify("目标 · " .. t.name)
    end
    if #list == 0 then return warn("没有可执行目标，请先 :ProjectReload") end
    if name == "" then
        return vim.ui.select(list, { prompt = "构建 / 运行 / 调试目标", format_item = function(t)
            return t.name .. "  " .. t.config
        end }, select)
    end
    for _, t in ipairs(list) do if t.name == name then return select(t) end end
    warn("目标不存在 · " .. name)
end

function M.info(root, health)
    local profile = p.profile(root)
    local dir = p.build(root)
    local c = cache(dir)
    local db = p.directory(root)
    local lines = {
        "工程      " .. root,
        "选择      " .. (profile.dir and "显式" or "自动"),
        "构建目录  " .. (dir or "未配置"),
        "编译数据库 " .. (db or "未找到"),
        "配置      " .. (c.CMAKE_BUILD_TYPE or "—"),
        "编译器    " .. (c.CMAKE_CXX_COMPILER or "—"),
        "目标      " .. (profile.target or "运行时选择"),
        "测试      " .. (c.BUILD_TESTING or "—"),
    }
    if dir and vim.uv.fs_realpath(dir .. "/compile_commands.json") ~= (db and vim.uv.fs_realpath(db .. "/compile_commands.json")) then
        lines[#lines + 1] = "⚠ 构建目录与编译数据库不一致，使用 :ProjectProfile 选择"
    end
    if dir and vim.fn.globpath(dir .. "/.cmake/api/v1/reply", "codemodel-v2-*.json") == "" then
        lines[#lines + 1] = "⚠ 未生成 File API，请执行 :ProjectReload"
    end
    if dir and c.CMAKE_HOME_DIRECTORY and vim.uv.fs_realpath(c.CMAKE_HOME_DIRECTORY) ~= vim.uv.fs_realpath(root) then
        lines[#lines + 1] = "⚠ 构建目录属于其他源码树"
    end
    local cm = package.loaded["cmake-tools"]
    if cm and vim.fn.getcwd() == root and profile.dir then
        local ok, value = pcall(cm.get_build_directory)
        if ok and value and vim.fs.normalize(tostring(value)) ~= dir then
            lines[#lines + 1] = "⚠ 原生 :CMake* 使用独立目录 " .. tostring(value) .. "，请用工程快捷键"
        end
    end
    if health then
        for _, tool in ipairs({ "cmake", "ctest", "c++", "clangd", "gdb", "git", "fzf", "rg", "lazygit", "clang-format",
            "clang-tidy", "gcovr", "gprofng", "python3", "pyright-langserver", "ruff", "lua-language-server", "stylua",
            "cmake-language-server", "bash-language-server", "shellcheck", "shfmt", "yaml-language-server", "vscode-json-language-server" }) do
            local path = vim.fn.exepath(tool)
            lines[#lines + 1] = path ~= "" and ("✓ " .. tool .. "  " .. path) or ("– " .. tool .. "  未安装")
        end
        for _, client in ipairs(vim.lsp.get_clients()) do
            lines[#lines + 1] = "LSP  " .. client.name .. "  " .. (client.root_dir or "单文件")
        end
    end
    return lines
end

local function panel(root, lines)
    vim.cmd("botright 14new")
    vim.bo.buftype, vim.bo.bufhidden, vim.bo.swapfile = "nofile", "wipe", false
    vim.b.ide_root = root
    api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.modifiable = false
    vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = true })
end

function M.command(cmd, o)
    local root = p.current()
    if cmd == "ProjectSelect" then
        local dir = vim.fn.fnamemodify(o.args, ":p")
        if vim.fn.isdirectory(dir) == 0 then return warn("找不到工程目录") end
        vim.cmd("tabnew")
        vim.cmd("tcd " .. vim.fn.fnameescape(dir))
        vim.t.ide_root = vim.fn.getcwd()
        return
    end
    if cmd == "ProjectInfo" or cmd == "IDEHealth" then return panel(root, M.info(root, cmd == "IDEHealth")) end
    if cmd == "ProjectProfile" then return profiles(root, o.args) end
    if cmd == "ProjectReload" then
        local dir = p.build(root)
        if not dir then return warn("请先选择 :ProjectProfile") end
        return configure(root, dir, true)
    end
    local ctx = cpp.context()
    if not ctx then return end
    if cmd == "ProjectTarget" then return select_target(ctx, o.args) end
    local profile = p.profile(root)
    if cmd == "ProjectArgs" then
        if not profile.target then return warn("请先执行 :ProjectTarget") end
        profile.args = o.fargs
        state.write(root, "profile", profile)
        return
    end
    if cmd == "ProjectBuild" then
        if not profile.target then return tasks.run(ctx, { "cmake", "--build", ctx.dir }) end
        return cpp.choose(ctx, false, function(t) cpp.build(ctx, t, function() end) end)
    end
    if cmd == "ProjectInstall" then return tasks.run(ctx, { "cmake", "--install", ctx.dir }) end
    if cmd == "ProjectRun" then
        return cpp.choose(ctx, false, function(t, args)
            cpp.build(ctx, t, function()
                vim.cmd("botright 12new")
                vim.b.ide_root = root
                vim.fn.jobstart(vim.list_extend({ t.file }, args), { cwd = root, term = true })
                vim.cmd.startinsert()
            end)
        end)
    end
end
return M
