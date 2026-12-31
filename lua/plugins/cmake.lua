return {
    "Civitasv/cmake-tools.nvim",
    ft = "cmake",
    event = {
        "BufReadPre CMakePresets.json,CMakeUserPresets.json,cmake-presets.json,cmake-user-presets.json",
        "BufReadPre CMakeVariants.json,CMakeVariants.yaml,cmake-variants.json,cmake-variants.yaml,CMakeKits.json,CMakeKits.yaml",
    },
    cmd = {
        "CMakeGenerate", "CMakeClean", "CMakeBuild", "CMakeQuickBuild", "CMakeInstall",
        "CMakeStopExecutor", "CMakeStopRunner", "CMakeCloseExecutor", "CMakeCloseRunner",
        "CMakeOpenExecutor", "CMakeOpenRunner", "CMakeOpenCache", "CMakeRun", "CMakeQuickRun",
        "CMakeRunCurrentFile", "CMakeBuildCurrentFile", "CMakeLaunchArgs", "CMakeSelectBuildType",
        "CMakeSelectKit", "CMakeSelectConfigurePreset", "CMakeSelectBuildPreset", "CMakeSelectBuildTarget",
        "CMakeSelectLaunchTarget", "CMakeTargetSettings", "CMakeSettings", "CMakeSelectCwd",
        "CMakeSelectBuildDir", "CMakeRunTest", "CMakeQuickStart",
    },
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
