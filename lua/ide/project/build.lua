-- Build and launch using the active project, configuration and target.
local M = {}
local project = require("ide.project.workspace")
local api = vim.api
local tasks = require("ide.tasks")
local cmake = require("ide.project.cmake")

local function warn(text) vim.notify(text, vim.log.levels.WARN, { title = "C++" }) end

function M.configuration(root, dir)
    local types = cmake.cache(dir).CMAKE_CONFIGURATION_TYPES
    if not types then return end
    local profile = project.profile(root)
    local cm = not profile.dir and cmake.tools(root)
    local selected = profile.config or (cm and cm.get_config().build_type)
    local configs = vim.split(types, ";", { plain = true })
    return vim.tbl_contains(configs, selected) and selected or configs[1]
end

function M.config_args(ctx, argv, option)
    if ctx.config and ctx.config ~= "" then vim.list_extend(argv, { option or "--config", ctx.config }) end
    return argv
end

function M.context()
    local file = api.nvim_buf_get_name(0)
    local root = project.current()
    local dir, db = project.resolve(root, true)
    if not dir then return warn("No matching CMake build. Select a directory with :ProjectProfile.") end
    if vim.lsp.is_enabled("clangd") then require("ide.cpp.clangd").sync(root, db) end
    return {
        file = file,
        root = root,
        dir = dir,
        config = M.configuration(root, dir),
        tab = api.nvim_get_current_tabpage(),
    }
end

function M.choose(ctx, test, callback)
    local list = cmake.targets(ctx, test)
    if #list == 0 then
        return warn(
            test and "No executable target includes this file. Check the CMake test options and reconfigure."
                or "No CMake executable targets found. Run :ProjectReload first."
        )
    end
    local profile = project.profile(ctx.root)
    if not test and profile.target then
        for _, target in ipairs(list) do
            if target.name == profile.target and target.config == profile.config then
                return callback(target, profile.args or {})
            end
        end
        return warn("The launch target is no longer available. Select another with :ProjectTarget.")
    end
    local cm = not profile.dir and cmake.tools(ctx.root)
    if not test and cm and tostring(cm.get_build_directory()) == ctx.dir then
        local selected = cm.get_launch_target_path()
        for _, target in ipairs(list) do
            if target.file == selected then
                local args = vim.deepcopy(cm.get_launch_args() or {})
                ctx.launch = { file = selected, args = args }
                return callback(target, args)
            end
        end
    end
    if #list == 1 then return callback(list[1], {}) end
    vim.ui.select(list, {
        prompt = "CMake · Select an executable target",
        format_item = function(t) return t.name .. "  " .. t.config end,
    }, function(t)
        if t then callback(t, {}) end
    end)
end

local extensions = {}
for ext in ("c cc cpp cxx c++ h hh hpp hxx h++ ipp inl tpp cu cuh m mm ixx cppm cmake"):gmatch("%S+") do
    extensions[ext] = true
end

function M.ensure_saved(root)
    for _, b in ipairs(vim.fn.getbufinfo({ bufmodified = 1 })) do
        local opts = vim.bo[b.bufnr]
        local file = vim.fs.basename(b.name) or ""
        local ext = file:lower():match("%.([^%.]+)$")
        if
            opts.buftype == ""
            and vim.startswith(b.name, root .. "/")
            and (
                extensions[ext]
                or file == "CMakeLists.txt"
                or file == "CMakePresets.json"
                or file == "CMakeUserPresets.json"
                or opts.filetype == "cpp"
                or opts.filetype == "c"
                or opts.filetype == "cmake"
            )
        then
            warn("Save the file before building · " .. b.name)
            return false
        end
    end
    return true
end

function M.run(ctx, target, callback)
    if not M.ensure_saved(ctx.root) then return end
    if project.build_dir(ctx.root) ~= ctx.dir then return warn("The build profile changed.") end
    local argv = { "cmake", "--build", ctx.dir }
    local profile = vim.deepcopy(project.profile(ctx.root))
    if not target then
        local cm, dir = cmake.tools(ctx.root)
        local name = not profile.dir and cm and dir == ctx.dir and cm.get_build_target()
        if type(name) == "string" and name ~= "" then vim.list_extend(argv, { "--target", name }) end
        return tasks.run(ctx, M.config_args(ctx, argv))
    end
    vim.list_extend(argv, { "--target", target.name })
    if target.config and target.config ~= "" then vim.list_extend(argv, { "--config", target.config }) end
    tasks.run(ctx, argv, function(ok)
        if not ok or not callback then return end
        if
            ctx.tab ~= api.nvim_get_current_tabpage()
            or project.current() ~= ctx.root
            or project.build_dir(ctx.root) ~= ctx.dir
            or not vim.deep_equal(profile, project.profile(ctx.root))
            or M.configuration(ctx.root, ctx.dir) ~= ctx.config
        then
            return warn("Automatic launch canceled because the project, launch settings, or tab changed.")
        end
        if ctx.launch then
            local cm = cmake.tools(ctx.root)
            if
                not cm
                or ctx.launch.file ~= cm.get_launch_target_path()
                or not vim.deep_equal(ctx.launch.args, cm.get_launch_args() or {})
            then
                return warn("Automatic launch canceled because CMake launch settings changed.")
            end
        end
        if M.ensure_saved(ctx.root) then callback() end
    end)
end

function M.launch_debugger(ctx, target, args)
    require("lazy").load({ plugins = { "nvim-gdb" } })
    require("ide.gdb").debug(target.file, args, ctx.root, target.stop)
end

function M.debug()
    local ctx = M.context()
    if not ctx then return end
    M.choose(ctx, false, function(target, args)
        M.run(ctx, target, function() M.launch_debugger(ctx, target, args) end)
    end)
end

-- Separate Debug tree. No changes to the active build or clangd's compile flags.
function M.sanitize(options)
    local ctx = M.context()
    if not ctx then return end
    M.choose(ctx, false, function(target)
        local dir = ctx.dir .. "/asan-ubsan"
        if not M.ensure_saved(ctx.root) then return end
        if project.build_dir(ctx.root) ~= ctx.dir or not cmake.compatible(ctx.root, dir) then
            return warn("Check the build profile and sanitizer build directory.")
        end
        local flags = "-fsanitize=address,undefined -fno-omit-frame-pointer"
        local argv = {
            "cmake",
            "-S",
            ctx.root,
            "-B",
            dir,
            "-DCMAKE_BUILD_TYPE=Debug",
            "-DCMAKE_C_FLAGS=" .. flags,
            "-DCMAKE_CXX_FLAGS=" .. flags,
        }
        -- Keep compiler and local dependency paths, without copying optimized flags.
        for _, line in ipairs(vim.fn.readfile(ctx.dir .. "/CMakeCache.txt")) do
            local key, kind, value = line:match("^([%w_]+):(%w+)=(.+)$")
            if
                key
                and (
                    key == "CMAKE_CXX_COMPILER"
                    or key == "CMAKE_C_COMPILER"
                    or key == "CMAKE_TOOLCHAIN_FILE"
                    or key == "CMAKE_PREFIX_PATH"
                    or key == "BUILD_TESTING"
                    or (kind == "PATH" and key:match("_SOURCE_DIR$"))
                )
            then
                table.insert(argv, "-D" .. key .. "=" .. value)
            end
        end
        for _, arg in ipairs(options) do
            if not arg:match("^%-D[^=]+=") then return warn("Specify additional CMake options as -DNAME=VALUE.") end
            table.insert(argv, arg)
        end
        tasks.run(ctx, argv, function(ok)
            if not ok or not cmake.owns(ctx.root, dir) or not M.ensure_saved(ctx.root) then return end
            tasks.run(ctx, { "cmake", "--build", dir, "--config", "Debug", "--target", target.name }, function(built)
                if built then vim.notify("ASan + UBSan · " .. target.name .. " · " .. dir) end
            end)
        end)
    end)
end

return M
