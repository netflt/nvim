-- Register only command stubs. Tools, file API and job handlers load on first use.
vim.api.nvim_create_user_command("IDEHelp", function()
    vim.cmd("sview " .. vim.fn.fnameescape(vim.fn.stdpath("config") .. "/LINUX_IDE.md"))
end, { desc = "查看 Linux IDE 使用手册" })

local function command(name, group, nargs, complete)
    vim.api.nvim_create_user_command(name, function(o)
        require("ide." .. group).command(name, group == "tasks" and o.fargs or o)
    end, { nargs = nargs or 0, complete = complete })
end
for _, name in ipairs({ "ProjectInfo", "ProjectReload", "ProjectBuild", "ProjectRun", "ProjectInstall", "IDEHealth" }) do
    command(name, "project")
end
command("ProjectSelect", "project", 1, "dir")
command("ProjectProfile", "project", "?", "dir")
command("ProjectTarget", "project", "?")
command("ProjectArgs", "project", "*")
for _, name in ipairs({ "TaskStop", "TaskLog", "TaskHistory", "TaskRepeat" }) do command(name, "tasks") end
command("TaskRun", "tasks", "+", "shellcmd")
command("CppCoverage", "tools", "?", "dir")
command("TestExplorer", "tests", "?")
command("TestAll", "tests", "?")
command("TestFailed", "tests")
command("DebugProfile", "debug", "?")
command("DebugSave", "debug", "?")
command("DebugRestore", "debug", "?")
command("DebugForget", "debug", "?")
for _, name in ipairs({ "CppAnalyze", "CppProfile", "IDEGit", "LocalHistory" }) do
    command(name, "tools")
end

-- Leave CMake Tools' original commands and preset selection available in automatic mode.
local function dispatch(key, profile, fallback, desc)
    vim.keymap.set("n", "<leader>c" .. key, function()
        local p = require("config.cpp_project")
        vim.cmd(p.profile(p.current()).dir and profile or fallback)
    end, { desc = desc })
end
dispatch("g", "ProjectReload", "CMakeGenerate", "生成当前构建配置")
dispatch("b", "ProjectBuild", "CMakeBuild", "构建当前目标")
dispatch("i", "ProjectInstall", "CMakeInstall", "安装当前构建")
dispatch("R", "ProjectRun", "CMakeRun", "运行当前目标")
dispatch("E", "TestExplorer", "CMakeRunTest", "选择 CTest 测试")
vim.keymap.set("n", "<leader>cp", "<cmd>ProjectProfile<cr>", { desc = "工程构建配置" })
vim.keymap.set("n", "<leader>dP", "<cmd>DebugProfile<cr>", { desc = "选择调试配置" })
