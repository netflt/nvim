local M = {}
local workspace = require("ide.project.workspace")
local build = require("ide.project.build")
local cmake = require("ide.project.cmake")
local tasks = require("ide.tasks")
local state = require("ide.state")

local function warn(msg) vim.notify(msg, vim.log.levels.WARN) end

local function activate(root, dir, reload)
    if not workspace.select_profile(root, dir, reload) then return false end
    if workspace.current() == root then vim.t.ide_root = root end
    return true
end

local function configure(root, dir, force, options)
    if tasks.active(root) then return warn("Wait for the current task to finish or run :TaskStop.") end
    if vim.fn.filereadable(root .. "/CMakeLists.txt") == 0 then
        return warn("No CMakeLists.txt found in the project root.")
    end
    local c = cmake.cache(dir)
    if not c.CMAKE_HOME_DIRECTORY and not options then return warn("No valid CMakeCache.txt found in " .. dir) end
    if not cmake.compatible(root, dir) then
        return warn("This build directory belongs to another project or has an invalid cache · " .. dir)
    end
    local function ready()
        local reply = dir .. "/.cmake/api/v1/reply"
        return vim.fn.filereadable(dir .. "/compile_commands.json") == 1
            and vim.fn.globpath(reply, "index-*.json") ~= ""
            and vim.fn.globpath(reply, "codemodel-v2-*.json") ~= ""
    end
    if not force and cmake.owns(root, dir) and ready() then return activate(root, dir) end
    if not build.ensure_saved(root) then return end
    local query = dir .. "/.cmake/api/v1/query"
    vim.fn.mkdir(query, "p")
    if vim.fn.filereadable(query .. "/codemodel-v2") == 0 then vim.fn.writefile({}, query .. "/codemodel-v2") end
    local argv = { "cmake", "-S", root, "-B", dir, "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" }
    vim.list_extend(argv, options or {})
    tasks.run({ root = root, dir = dir }, argv, function(ok)
        if not ok then return end
        if not ready() then
            return warn("Missing compilation database or CMake File API metadata. The current profile is unchanged.")
        end
        activate(root, dir, true)
    end)
end

-- The configure shortcut can bootstrap an unconfigured CMake project.
-- :ProjectReload always operates on an existing build directory.
function M.generate()
    local root = workspace.current()
    if not workspace.profile(root).dir and not workspace.build_dir(root) and cmake.tools(root, true) then
        if tasks.active(root) then return warn("A project task is already running.") end
        if build.ensure_saved(root) then vim.cmd("CMakeGenerate") end
        return
    end
    vim.cmd("ProjectReload")
end

local function profiles(root, path)
    if tasks.active(root) then return warn("Wait for the current task to finish or run :TaskStop.") end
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
        local c = cmake.cache(dir)
        if cmake.owns(root, dir) then
            table.insert(list, { dir = dir, name = dir:sub(#root + 2) .. "  ·  " .. (c.CMAKE_BUILD_TYPE or "multi") })
        end
    end
    cmake.each_build_dir(root, add)
    if #list == 0 then return warn("Configure the project first, for example with :ProjectProfile Debug.") end
    vim.ui.select(list, {
        prompt = "Select a build profile (regenerate metadata if needed)",
        format_item = function(x) return x.name end,
    }, function(x)
        if x then configure(root, x.dir) end
    end)
end

local function select_target(ctx, name)
    local list = cmake.targets(ctx, false)
    local function select(t)
        if not t then return end
        if workspace.build_dir(ctx.root) ~= ctx.dir then return warn("The build profile changed.") end
        local data = { dir = ctx.dir, target = t.name, config = t.config }
        if not workspace.profile(ctx.root).dir and not workspace.select_profile(ctx.root, ctx.dir) then return end
        local current = workspace.profile(ctx.root)
        current.target, current.config, current.args = t.name, t.config, nil
        state.write(ctx.root, "profile", data)
        vim.cmd.redrawstatus()
        vim.notify("Target · " .. t.name)
    end
    if #list == 0 then return warn("No executable targets found. Run :ProjectReload first.") end
    if name == "" then
        return vim.ui.select(list, {
            prompt = "Select a build, run, and debug target",
            format_item = function(t) return t.name .. "  " .. t.config end,
        }, select)
    end
    for _, t in ipairs(list) do
        if t.name == name and (not ctx.config or t.config == ctx.config) then return select(t) end
    end
    warn("Target not found · " .. name)
end

function M.command(cmd, o)
    local root = workspace.current()
    if cmd == "ProjectSelect" then
        local dir = vim.fn.fnamemodify(o.args, ":p")
        if vim.fn.isdirectory(dir) == 0 then return warn("Project directory not found.") end
        vim.cmd("tabnew")
        vim.cmd("tcd " .. vim.fn.fnameescape(dir))
        vim.t.ide_root = vim.fn.getcwd()
        return
    end
    if cmd == "ProjectProfile" then return profiles(root, o.args) end
    if cmd == "ProjectReload" then
        local dir = workspace.build_dir(root)
        if not dir then return warn("Select a build profile with :ProjectProfile first.") end
        return configure(root, dir, true)
    end
    local ctx = build.context()
    if not ctx then return end
    if cmd == "ProjectTarget" then return select_target(ctx, o.args) end
    local profile = workspace.profile(root)
    if cmd == "ProjectArgs" then
        if not profile.target then return warn("Select an executable with :ProjectTarget first.") end
        profile.args = o.fargs
        state.write(root, "profile", profile)
        return
    end
    if cmd == "ProjectBuild" then
        if not profile.target then return build.run(ctx) end
        return build.choose(ctx, false, function(t) build.run(ctx, t) end)
    end
    if cmd == "ProjectInstall" then return tasks.run(ctx, build.config_args(ctx, { "cmake", "--install", ctx.dir })) end
    if cmd == "ProjectRun" then
        return build.choose(ctx, false, function(t, args)
            build.run(ctx, t, function() tasks.terminal(ctx, vim.list_extend({ t.file }, args)) end)
        end)
    end
end
return M
