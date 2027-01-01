-- Resolve settings when clangd starts for a root, not when Neovim starts.
local M = {}
local chosen, overrides = {}, {}
local cmake = require("ide.project.cmake")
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
    if not job and not overrides[root] and not (data and data.dir) then return "" end
    local text = data and data.dir and vim.fs.basename(data.dir) .. (data.target and (" · " .. data.target) or "")
        or ""
    if overrides[root] then text = text .. " [DB override]" end
    return (job and "▶ " or "") .. text:gsub("%%", "%%%%")
end

function M.profile(root)
    if chosen[root] == nil then
        local data = state.read(root, "profile")
        if type(data.dir) == "string" and cmake.owns(root, data.dir) then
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
    local root = M.language_root(vim.api.nvim_get_current_buf())
    if not root then return M.root(file) end
    roots[vim.api.nvim_get_current_buf()] = root
    return root
end

local cache = require("ide.cache")
local declarations = cache.new(32)
local function has_project(path, stat)
    local previous = declarations.get(path)
    if previous and cache.same_file(previous.stat, stat) then return previous.project end
    local ok, lines = pcall(vim.fn.readfile, path, "", 100)
    if not ok then return true end
    local project = ("\n" .. table.concat(lines, "\n")):lower():find("\n%s*project%s*%(") ~= nil
    declarations.put(path, { stat = stat, project = project })
    return project
end

-- Check markers directly in a single upward pass. Directory timestamps alone
-- cannot distinguish rapid add/remove operations or dangling database links.
local markers = { "compile_commands.json", "compile_flags.txt", "CMakePresets.json", ".git" }
local builds = { "Makefile", "meson.build", "configure.ac", "build.ninja" }
local function contains(dir, names)
    for _, name in ipairs(names) do
        if vim.uv.fs_stat(dir .. "/" .. name) then return true end
    end
    return false
end

function M.root(file)
    if file:sub(1, 1) ~= "/" then file = vim.fs.abspath(file) end
    local source, fallback
    for dir in vim.fs.parents(file) do
        local path = dir .. "/CMakeLists.txt"
        local stat = vim.uv.fs_stat(path)
        if stat and stat.type == "file" then
            -- Prefer a nested project() over its parent. An add_library()
            -- subdirectory shares its parent's compilation database.
            source = dir
            if has_project(path, stat) then return dir end
        end
        if contains(dir, markers) then return source or fallback or dir end
        if not source and not fallback and contains(dir, builds) then fallback = dir end
    end
    return source or fallback or vim.fs.dirname(file)
end

function M.language_root(buf)
    local file = vim.api.nvim_buf_get_name(buf)
    if file == "" then return end
    if vim.startswith(file, "/usr/include/") or vim.startswith(file, "/usr/local/include/") then
        -- Reuse the originating project when navigating into system headers.
        -- A standalone system header should not start a server per include directory.
        if roots[buf] then return roots[buf] end
        local previous = vim.fn.bufnr("#")
        if previous > 0 then
            local client = vim.lsp.get_clients({ name = "clangd", bufnr = previous })[1]
            if client then roots[buf] = client.root_dir end
        end
        return roots[buf]
    end
    return M.root(file)
end

function M.overridden(root) return overrides[root] ~= nil end

local function database(root, dir)
    local real = vim.uv.fs_realpath(dir .. "/compile_commands.json")
    if not real and vim.fn.filereadable(dir .. "/compile_flags.txt") ~= 1 then return false end
    -- A root-level compilation database can be a symlink into a build tree.
    return cmake.compatible(root, dir) and (not real or cmake.compatible(root, vim.fs.dirname(real)))
end

local function cmake_dir(root, load)
    local _, dir = cmake.tools(root, load)
    if dir and cmake.owns(root, dir) then return dir end
end

local function detect(root, load)
    local active = cmake_dir(root, load)
    if active then return active end
    if database(root, root) then
        local real = vim.uv.fs_realpath(root .. "/compile_commands.json")
        if real and cmake.owns(root, vim.fs.dirname(real)) then return vim.fs.dirname(real) end
        return root
    end

    -- Prefer the newest compatible database. Break timestamp ties by path.
    local best, latest, multiple
    local function consider(dir)
        local stat = vim.uv.fs_stat(dir .. "/compile_commands.json")
        if not stat or stat.type ~= "file" or not database(root, dir) then return end
        if best then multiple = true end
        local time = stat.mtime
        if
            not latest
            or time.sec > latest.sec
            or (time.sec == latest.sec and time.nsec > latest.nsec)
            or (time.sec == latest.sec and time.nsec == latest.nsec and dir < best)
        then
            best, latest = dir, time
        end
    end
    cmake.each_build_dir(root, consider)
    -- With multiple databases, respect the saved CMake preset on a fresh startup.
    if multiple and not load then
        active = cmake_dir(root, true)
        if active then return active end
    end
    return best
end

-- Load saved CMake Tools settings for project actions only. An ordinary
-- FileType event can use the active settings without loading the plugin.
function M.resolve(root, load)
    local dir = M.profile(root).dir or detect(root, load)
    local db = overrides[root] or dir
    return dir and cmake.owns(root, dir) and dir or nil, db and database(root, db) and db or nil
end

function M.database_dir(root)
    local _, db = M.resolve(root)
    return db
end

function M.build_dir(root)
    local dir = M.resolve(root, true)
    return dir
end

function M.command(base, root)
    local cmd = vim.list_slice(base)
    local dir = root and M.database_dir(root)
    if dir and dir ~= root then cmd[#cmd + 1] = "--compile-commands-dir=" .. dir end
    return cmd, dir
end

local function sync_clangd(root)
    local db = M.database_dir(root)
    if vim.lsp.is_enabled("clangd") then require("ide.cpp.clangd").sync(root, db, true) end
    vim.cmd.redrawstatus()
    vim.notify("clangd · " .. (db or "Automatic detection"))
end

function M.override(path)
    local root = M.current()
    local dir
    if path ~= "" then
        dir = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
        if not database(root, dir) then
            return vim.notify("No compatible compilation database found in " .. dir, vim.log.levels.WARN)
        end
    end
    overrides[root] = dir
    sync_clangd(root)
end

function M.select_profile(root, dir, reload)
    local current = M.profile(root)
    local profile = {}
    if dir ~= "" then
        if not cmake.owns(root, dir) or not database(root, dir) then
            vim.notify("Invalid build or compilation database for this project · " .. dir, vim.log.levels.WARN)
            return false
        end
        profile = current.dir == dir and current or { dir = dir }
    end
    local changed = current.dir ~= profile.dir or overrides[root] ~= nil
    state.write(root, "profile", profile)
    chosen[root], overrides[root] = profile, nil
    if changed or reload then sync_clangd(root) end
    return true
end

return M
