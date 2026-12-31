-- Resolve settings when clangd starts for a root, not when Neovim starts.
local M = {}
local chosen = {}
local state = require("ide.state")
local roots = {}
vim.api.nvim_create_autocmd("LspAttach", {
    callback = function(ev)
        local client = vim.lsp.get_client_by_id(ev.data.client_id)
        if client and client.name == "clangd" then roots[ev.buf] = client.root_dir end
    end,
})
vim.api.nvim_create_autocmd("BufWipeout", { callback = function(ev) roots[ev.buf] = nil end })

function M.status()
    local root = vim.b.ide_root or roots[vim.api.nvim_get_current_buf()] or vim.t.ide_root
    local data = chosen[root]
    local tasks = package.loaded["ide.tasks"]
    local job = tasks and tasks.active(root)
    if not job and not (data and data.dir) then return "" end
    local text = data and data.dir and vim.fs.basename(data.dir) .. (data.target and (" · " .. data.target) or "") or ""
    return (job and "▶ " or "") .. text:gsub("%%", "%%%%")
end

function M.profile(root)
    if chosen[root] == nil then
        local data = state.read(root, "profile")
        if type(data.dir) == "string" and vim.fn.filereadable(data.dir .. "/CMakeCache.txt") == 1 then
            chosen[root] = data
        else
            chosen[root] = {}
        end
    end
    return chosen[root]
end

function M.current()
    if vim.b.ide_root then return vim.b.ide_root end
    local file = vim.api.nvim_buf_get_name(0)
    if file == "" or vim.bo.buftype ~= "" then return vim.t.ide_root or vim.fn.getcwd() end
    local root = M.root(file)
    roots[vim.api.nvim_get_current_buf()] = root
    return root
end

function M.root(file)
    local root = vim.fs.root(file, { "compile_commands.json", "compile_flags.txt", "CMakePresets.json", ".git" })
    if root and vim.fn.filereadable(root .. "/CMakeLists.txt") == 1 then return root end
    local source = vim.fs.root(file, { "CMakeLists.txt", "Makefile", "meson.build", "configure.ac", "build.ninja" })
    if source and (not root or vim.startswith(source, root .. "/")) then return source end
    return root or vim.fs.dirname(file)
end

local function database(dir)
    return vim.fn.filereadable(dir .. "/compile_commands.json") == 1
        or vim.fn.filereadable(dir .. "/compile_flags.txt") == 1
end

local function cmake_dir(root, load)
    if vim.fn.getcwd() ~= root then return end
    local cm = package.loaded["cmake-tools"]
    if not cm and load and vim.fn.filereadable(root .. "/CMakeLists.txt") == 1 then
        cm = require("cmake-tools")
    end
    if cm then
        local ok, dir = pcall(cm.get_build_directory)
        if ok and dir then return vim.fs.normalize(tostring(dir)) end
    end
end

function M.directory(root)
    local profile = M.profile(root)
    if profile.dir then return profile.dir end
    if database(root) then return root end
    local active = cmake_dir(root)
    if active and database(active) then return active end

    -- A freshly generated debug tree must not silently displace the normal
    -- development database when opening a preset-based project.
    if vim.fn.filereadable(root .. "/CMakePresets.json") == 1 and database(root .. "/build/dev") then
        return root .. "/build/dev"
    end

    -- Search only common build containers, never the entire checkout.
    local best, latest, multiple
    local function consider(dir)
        local stat = vim.uv.fs_stat(dir .. "/compile_commands.json")
        if stat and best then multiple = true end
        if stat and (not latest or stat.mtime.sec > latest) then
            best, latest = dir, stat.mtime.sec
        end
    end
    for _, sub in ipairs({ "build", "out/build" }) do
        local base = root .. "/" .. sub
        consider(base)
        for name, kind in vim.fs.dir(base) do
            if kind == "directory" then consider(base .. "/" .. name) end
        end
    end
    for name, kind in vim.fs.dir(root) do
        if kind == "directory" and name:match("^cmake%-build") then consider(root .. "/" .. name) end
    end
    -- With multiple databases, respect the saved CMake preset on a fresh startup.
    if multiple and not active then
        active = cmake_dir(root, true)
        if active and database(active) then return active end
    end
    return best
end

function M.build(root)
    local dir = M.profile(root).dir or cmake_dir(root, true)
    if dir and vim.fn.filereadable(dir .. "/CMakeCache.txt") == 1 then return dir end
    dir = M.directory(root)
    if not dir then return end
    local real = vim.uv.fs_realpath(dir .. "/compile_commands.json")
    if real then dir = vim.fs.dirname(real) end
    if vim.fn.filereadable(dir .. "/CMakeCache.txt") == 1 then return dir end
end

function M.command(base, root)
    local cmd = vim.list_slice(base)
    local dir = root and M.directory(root)
    if dir and dir ~= root then cmd[#cmd + 1] = "--compile-commands-dir=" .. dir end
    return cmd
end

function M.select(path, root, persist)
    root = root or M.current()
    local new = {}
    if path ~= "" then
        local dir = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
        if not database(dir) then
            return vim.notify("找不到 compile_commands.json 或 compile_flags.txt", vim.log.levels.WARN)
        end
        new.dir = dir
        if dir == M.profile(root).dir then new = vim.deepcopy(M.profile(root)) end
    end
    if persist then state.write(root, "profile", new) end
    chosen[root] = new
    for _, client in ipairs(vim.lsp.get_clients({ name = "clangd" })) do
        if client.root_dir == root then
            -- Restart only this workspace. Other open projects may use different flags.
            local buffers = vim.tbl_keys(client.attached_buffers)
            client:stop()
            local deadline = vim.uv.now() + 5000
            local function restart()
                if vim.lsp.get_client_by_id(client.id) then
                    if vim.uv.now() < deadline then return vim.defer_fn(restart, 100) end
                    return vim.notify("clangd 退出超时，可执行 :LspRestart clangd", vim.log.levels.WARN)
                end
                if not vim.lsp.is_enabled("clangd") then return end
                for _, buf in ipairs(buffers) do
                    if vim.api.nvim_buf_is_loaded(buf) and M.root(vim.api.nvim_buf_get_name(buf)) == root then
                        local config = vim.deepcopy(vim.lsp.config.clangd)
                        config.root_dir = root
                        vim.lsp.start(config, { bufnr = buf })
                    end
                end
            end
            vim.defer_fn(restart, 100)
        end
    end
    vim.cmd.redrawstatus()
    vim.notify("clangd · " .. (M.directory(root) or "自动查找"))
end

return M
