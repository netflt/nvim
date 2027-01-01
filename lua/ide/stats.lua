-- Collect on demand only. Linux exposes the child PIDs of this editor thread.
local M = {}

function M.clangd_rss()
    local ok, children = pcall(vim.fn.readfile, "/proc/thread-self/children")
    if not ok then return end
    local kib = 0
    for pid in (children[1] or ""):gmatch("%d+") do
        local read, lines = pcall(vim.fn.readfile, "/proc/" .. pid .. "/status")
        if read and (lines[1] or ""):match("^Name:%s*clangd") then
            kib = kib + (tonumber(table.concat(lines, "\n"):match("VmRSS:%s*(%d+)")) or 0)
        end
    end
    return kib / 1024
end

function M.lines()
    local active, idle = 0, 0
    local servers = {}
    for _, client in ipairs(vim.lsp.get_clients({ name = "clangd", _uninitialized = true })) do
        local count = vim.tbl_count(client.attached_buffers)
        if count == 0 then
            idle = idle + 1
        else
            active = active + 1
        end
        servers[#servers + 1] = ("  #%d  %d buffers  %s"):format(client.id, count, client.root_dir or "—")
    end
    local tasks, gdb = package.loaded["ide.tasks"], package.loaded.nvimgdb
    local rss = M.clangd_rss()
    local lines = {
        ("Neovim RSS             %.1f MiB"):format(vim.uv.resident_set_memory() / 1048576),
        "Loaded buffers         " .. #vim.fn.getbufinfo({ bufloaded = 1 }),
        "Active clangd          " .. active,
        "Idle clangd            " .. idle,
        "clangd RSS (sum)       " .. (rss and ("%.1f MiB"):format(rss) or "Unavailable"),
        "Active tasks           " .. (tasks and tasks.count() or 0),
        "GDB sessions           " .. vim.tbl_count(gdb and gdb.apps or {}),
    }
    local symbols = package.loaded["ide.cpp.symbols"]
    if symbols then
        local s = symbols.stats()
        lines[#lines + 1] = ("C++ symbol lookups     %d cached, %d joined, %d sent"):format(
            s.hits,
            s.joined,
            s.requests
        )
    end
    return vim.list_extend(lines, servers)
end

local function check_lock(lines)
    local path = vim.fn.stdpath("config") .. "/lazy-lock.json"
    local ok, lock = pcall(function() return vim.json.decode(table.concat(vim.fn.readfile(path), "\n")) end)
    if not ok or type(lock) ~= "table" or not next(lock) then
        lines[#lines + 1] = "⚠ Missing or invalid lazy-lock.json"
        return
    end
    local plugins = require("lazy.core.config").plugins
    local found, git = pcall(require, "lazy.manage.git")
    if not found then
        lines[#lines + 1] = "⚠ Plugin revision check unavailable"
        return
    end
    local count = 0
    for name, expected in pairs(lock) do
        local plugin = plugins[name]
        local success, info = pcall(function() return plugin and git.info(plugin.dir) end)
        if success and info and type(expected) == "table" and info.commit and info.commit == expected.commit then
            count = count + 1
        else
            lines[#lines + 1] = "⚠ Missing plugin or lock mismatch · " .. name
        end
    end
    lines[#lines + 1] = ("Plugin versions        %d/%d match lock"):format(count, vim.tbl_count(lock))
end

function M.health(lines, root, db)
    local version = vim.version()
    lines[#lines + 1] = ("Neovim                 %d.%d.%d"):format(version.major, version.minor, version.patch)
    for _, opt in ipairs({ "undofile", "swapfile", "writebackup" }) do
        lines[#lines + 1] = (vim.o[opt] and "✓ " or "– ") .. opt
    end
    local c = vim.lsp.get_clients({ name = "clangd", bufnr = 0 })[1]
    if c and c.root_dir == root then
        lines[#lines + 1] = "clangd database        " .. (c.config.ide_database or "Automatic")
        if c.config.ide_database ~= db then lines[#lines + 1] = "⚠ clangd settings changed. Run :CppRestart." end
    elseif vim.bo.filetype == "c" or vim.bo.filetype == "cpp" then
        lines[#lines + 1] = "⚠ clangd is not ready for this buffer. Check :LspInfo or run :CppRestart."
    end
    if package.loaded.lazy then check_lock(lines) end
    vim.list_extend(lines, M.lines())
end

local function project_info(root, health)
    local p = require("ide.project.workspace")
    local profile = p.profile(root)
    local dir, db = p.resolve(root, true)
    local c = require("ide.project.cmake").cache(dir)
    local lines = {
        "Project root           " .. root,
        "Profile selection      " .. (profile.dir and "Explicit" or "Automatic"),
        "Build directory        " .. (dir or "Not configured"),
        "Compilation database   " .. (db or "Not found"),
        "Build type             "
            .. (dir and require("ide.project.build").configuration(root, dir) or c.CMAKE_BUILD_TYPE or "—"),
        "C++ compiler           " .. (c.CMAKE_CXX_COMPILER or "—"),
        "Launch target          " .. (profile.target or "Select at launch"),
        "Testing                " .. (c.BUILD_TESTING or "—"),
    }
    if p.overridden(root) then
        lines[#lines + 1] = "Temporary clangd override active. Clear with :CppBuildDir."
    elseif dir and not db then
        lines[#lines + 1] = "⚠ No compilation database for this build. Run :ProjectReload."
    elseif
        dir
        and vim.uv.fs_realpath(dir .. "/compile_commands.json")
            ~= (db and vim.uv.fs_realpath(db .. "/compile_commands.json"))
    then
        lines[#lines + 1] = "⚠ The compilation database does not match the build directory. Run :ProjectProfile."
    end
    if dir and vim.fn.globpath(dir .. "/.cmake/api/v1/reply", "codemodel-v2-*.json") == "" then
        lines[#lines + 1] = "⚠ Missing CMake File API metadata. Run :ProjectReload."
    end
    if profile.dir and not dir then
        lines[#lines + 1] = "⚠ The build directory belongs to a different source tree."
    end
    local cm = package.loaded["cmake-tools"]
    if cm and vim.fn.getcwd() == root then
        local ok, value = pcall(cm.get_build_directory)
        if ok and value and vim.fs.normalize(tostring(value)) ~= dir then
            lines[#lines + 1] = "⚠ CMake Tools uses a separate directory · "
                .. tostring(value)
                .. ". Use the project shortcuts for the active profile."
        end
    end
    if health then
        M.health(lines, root, db)
        for _, tool in ipairs({
            "cmake",
            "ctest",
            "c++",
            "clangd",
            "gdb",
            "git",
            "fzf",
            "rg",
            "lazygit",
            "clang-format",
            "clang-tidy",
            "gcovr",
            "gprofng",
            "python3",
            "pyright-langserver",
            "ruff",
            "lua-language-server",
            "stylua",
            "cmake-language-server",
            "bash-language-server",
            "shellcheck",
            "shfmt",
            "yaml-language-server",
            "vscode-json-language-server",
        }) do
            local path = vim.fn.exepath(tool)
            lines[#lines + 1] = path ~= "" and ("✓ " .. tool .. "  " .. path) or ("– " .. tool .. "  Not installed")
        end
        for _, client in ipairs(vim.lsp.get_clients()) do
            lines[#lines + 1] = "LSP  " .. client.name .. "  " .. (client.root_dir or "Single file")
        end
    end
    return lines
end

local function panel(root, lines)
    vim.cmd("botright 14new")
    vim.bo.buftype, vim.bo.bufhidden, vim.bo.swapfile = "nofile", "wipe", false
    vim.b.ide_root = root
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.modifiable = false
    vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = true })
end

function M.command(cmd)
    local root = require("ide.project.workspace").current()
    local lines = cmd == "IDEStats" and M.lines() or project_info(root, cmd == "IDEHealth")
    panel(root, lines)
end

return M
