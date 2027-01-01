return {
    "Civitasv/cmake-tools.nvim",
    ft = "cmake",
    event = {
        "BufReadPre CMakePresets.json,CMakeUserPresets.json,cmake-presets.json,cmake-user-presets.json",
        "BufReadPre CMakeVariants.json,CMakeVariants.yaml,cmake-variants.json,cmake-variants.yaml,CMakeKits.json,CMakeKits.yaml",
    },
    cmd = {
        "CMakeGenerate",
        "CMakeClean",
        "CMakeBuild",
        "CMakeQuickBuild",
        "CMakeInstall",
        "CMakeStopExecutor",
        "CMakeStopRunner",
        "CMakeCloseExecutor",
        "CMakeCloseRunner",
        "CMakeOpenExecutor",
        "CMakeOpenRunner",
        "CMakeOpenCache",
        "CMakeRun",
        "CMakeQuickRun",
        "CMakeRunCurrentFile",
        "CMakeBuildCurrentFile",
        "CMakeLaunchArgs",
        "CMakeSelectBuildType",
        "CMakeSelectKit",
        "CMakeSelectConfigurePreset",
        "CMakeSelectBuildPreset",
        "CMakeSelectBuildTarget",
        "CMakeSelectLaunchTarget",
        "CMakeTargetSettings",
        "CMakeSettings",
        "CMakeSelectCwd",
        "CMakeSelectBuildDir",
        "CMakeRunTest",
        "CMakeQuickStart",
    },
    config = function(_, opts)
        -- The plugin names its session file after the cwd at VimLeavePre.
        -- Never save one tab's CMake configuration in another project's file.
        local session = require("cmake-tools.session")
        local save = session.save
        session.save = function(config)
            local root = vim.uv.fs_realpath(config.cwd)
            if root and root == vim.uv.fs_realpath(vim.uv.cwd()) then return save(config) end
        end
        require("cmake-tools").setup(opts)
    end,
    opts = {
        cmake_use_preset = true,
        -- Profiles own regeneration. Saving a file must not build another preset.
        cmake_regenerate_on_save = false,
        cmake_generate_options = { "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" },
        cmake_build_directory = function()
            return vim.fn.has("win32") == 1 and "build\\${variant:buildType}" or "build/${variant:buildType}"
        end,
        cmake_compile_commands_options = { action = "soft_link" },
        cmake_executor = { name = "quickfix" },
        cmake_runner = { name = "terminal", opts = { name = "Main Terminal" } },
        cmake_notifications = { refresh_rate_ms = 250 },
        -- The built-in hint walks all target sources on CursorMoved and CursorMovedI.
        cmake_virtual_text_support = false,
    },
}
