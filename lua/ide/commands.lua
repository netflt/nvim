-- Register only command stubs. Tools, file API and job handlers load on first use.
vim.api.nvim_create_user_command(
    "IDEHelp",
    function() vim.cmd("sview " .. vim.fn.fnameescape(vim.fn.stdpath("config") .. "/docs/LINUX_IDE.md")) end,
    { desc = "Open the Linux IDE guide" }
)

vim.api.nvim_create_user_command("CppRestart", function()
    if not vim.lsp.is_enabled("clangd") then
        return vim.notify("clangd is disabled. Open a C++ file or use :LspStart clangd.", vim.log.levels.WARN)
    end
    require("ide.cpp.clangd").restart(require("ide.project.workspace").current())
end, { desc = "Restart clangd for the current project only" })

vim.api.nvim_create_user_command(
    "CppBuildDir",
    function(opts) require("ide.project.workspace").override(opts.fargs[1] or "") end,
    { nargs = "?", complete = "dir", desc = "Override the clangd database or omit the directory to clear the override" }
)

vim.api.nvim_create_user_command(
    "CppSanitize",
    function(opts) require("ide.project.build").sanitize(opts.fargs) end,
    { nargs = "*", desc = "Build with ASan and UBSan in a separate directory" }
)

vim.api.nvim_create_user_command(
    "FindAll",
    function() require("editor.search").open_all("files") end,
    { desc = "Find project files including build outputs and ignored files" }
)
vim.api.nvim_create_user_command(
    "GrepAll",
    function() require("editor.search").open_all("grep") end,
    { desc = "Search project contents including build outputs and ignored files" }
)

local function command(name, module, desc, nargs, complete)
    vim.api.nvim_create_user_command(
        name,
        function(o) require(module).command(name, o) end,
        { desc = desc, nargs = nargs or 0, complete = complete }
    )
end

command("IDEStats", "ide.stats", "Show memory, language servers, tasks and debuggers")
command("IDEHealth", "ide.stats", "Check project settings, tools, and language servers")
command("ImagePreview", "editor.image", "Preview a local image in a Sixel terminal", "?", "file")
command("ProjectInfo", "ide.stats", "Show the active project and build settings")
command("ProjectReload", "ide.project", "Regenerate the compilation database and CMake metadata")
command("ProjectBuild", "ide.project", "Build the selected or default target")
command("ProjectRun", "ide.project", "Build and run the selected executable")
command("ProjectInstall", "ide.project", "Install the current build")
command("ProjectSelect", "ide.project", "Open a project in a new tab", 1, "dir")
command("ProjectProfile", "ide.project", "Select a build profile", "?", "dir")
command("ProjectTarget", "ide.project", "Select an executable target", "?")
command("ProjectArgs", "ide.project", "Set or clear arguments for the selected target", "*")

command("TaskRun", "ide.tasks", "Run a command in the project root", "+", "shellcmd")
command("TaskStop", "ide.tasks", "Cancel the active task")
command("TaskLog", "ide.tasks", "Show the latest task log")
command("TaskHistory", "ide.tasks", "Browse recent tasks for this project")
command("TaskRepeat", "ide.tasks", "Repeat the last external command")
command("TestExplorer", "ide.project.tests", "Browse tests with an optional CTest label filter", "?")
command("TestAll", "ide.project.tests", "Run the CTest suite with an optional label filter", "?")
command("TestFailed", "ide.project.tests", "Rerun failures recorded by CTest")

command("DebugProfile", "ide.gdb.profiles", "Select or launch a debug profile", "?")
command("DebugSave", "ide.gdb.profiles", "Save the current debug profile", "?")
command("DebugRestore", "ide.gdb.profiles", "Restore saved breakpoints and watches", "?")
command("DebugForget", "ide.gdb.profiles", "Delete a saved debug profile", "?")
command("CppAnalyze", "ide.tools", "Run clang-tidy on the current file")
command("CppCoverage", "ide.tools", "Generate a coverage report with gcovr", "?", "dir")
command("CppProfile", "ide.tools", "Profile the selected target with gprofng")
command("IDEGit", "ide.tools", "Open LazyGit in the project root")
command("LocalHistory", "ide.tools", "Restore a revision from the current buffer's undo history")
