-- CMake Tools keeps one configuration for the entire process. A tab's cwd
-- alone cannot establish which source tree owns the current build.
local M = {}
local cache = require("ide.cache")
local caches = cache.new(8)

function M.cache(dir)
    if not dir then return {} end
    local path = dir .. "/CMakeCache.txt"
    local stat = vim.uv.fs_stat(path)
    if not stat or stat.type ~= "file" then return {} end
    local cached = caches.get(path)
    if cached and cache.same_file(cached.stat, stat) then return cached.values end
    local values = {}
    local ok, lines = pcall(vim.fn.readfile, path)
    if not ok then return values end
    for _, line in ipairs(lines) do
        local name, value = line:match("^(%w[%w_]*):%w+=(.*)$")
        if name then values[name] = value end
    end
    caches.put(path, { stat = stat, values = values })
    return values
end

local function same_root(root, path)
    local real = path and vim.uv.fs_realpath(path)
    return real ~= nil and real == vim.uv.fs_realpath(root)
end

function M.owns(root, dir) return same_root(root, M.cache(dir).CMAKE_HOME_DIRECTORY) end

function M.compatible(root, dir) return not vim.uv.fs_stat(dir .. "/CMakeCache.txt") or M.owns(root, dir) end

function M.tools(root, load)
    if not same_root(root, vim.fn.getcwd()) then return end
    local cm = package.loaded["cmake-tools"]
    if not cm and load and vim.fn.filereadable(root .. "/CMakeLists.txt") == 1 then
        local ok, plugin = pcall(require, "cmake-tools")
        if not ok then return end
        cm = plugin
    end
    if not cm or not cm.get_config or not same_root(root, cm.get_config().cwd) then return end
    local dir = cm.get_build_directory()
    if not dir then return end
    dir = vim.fs.normalize(tostring(dir))
    if M.compatible(root, dir) then return cm, dir end
end

-- Use the same bounded scan for automatic detection and the profile picker.
function M.each_build_dir(root, visit)
    for _, base in ipairs({ root .. "/build", root .. "/out/build", root }) do
        if base ~= root then visit(base) end
        for name, kind in vim.fs.dir(base) do
            if kind == "directory" and (base ~= root or name:match("^cmake%-build")) then visit(base .. "/" .. name) end
        end
    end
end

local function read_json(path)
    if not path or vim.fn.filereadable(path) ~= 1 then return end
    local ok, data = pcall(function() return vim.json.decode(table.concat(vim.fn.readfile(path), "\n")) end)
    if ok then return data end
end

-- CMake publishes a new index on generation. Cache immutable target lists
-- and return copies because the GoogleTest launcher adds a stop location.
local models = cache.new(4)
function M.targets(ctx, only_source)
    local reply = ctx.dir .. "/.cmake/api/v1/reply/"
    local indices = vim.fn.globpath(reply, "index-*.json", false, true)
    local index = indices[#indices]
    if not index then return {} end
    local stat = vim.uv.fs_stat(index)
    if not stat then return {} end
    local cached = models.get(ctx.dir)
    if not cached or cached.index ~= index or cached.root ~= ctx.root or not cache.same_file(cached.stat, stat) then
        local meta = read_json(index)
        local model
        for _, obj in ipairs(meta and meta.objects or {}) do
            if obj.kind == "codemodel" and obj.version.major == 2 then model = read_json(reply .. obj.jsonFile) end
        end
        if not model or vim.uv.fs_realpath(model.paths.source) ~= vim.uv.fs_realpath(ctx.root) then return {} end
        local entries = {}
        for _, cfg in ipairs(model.configurations) do
            for _, entry in ipairs(cfg.targets) do
                local data = read_json(reply .. entry.jsonFile)
                if not data then return {} end
                if data.type == "EXECUTABLE" and data.artifacts and data.artifacts[1] then
                    local path = data.artifacts[1].path
                    local sources = {}
                    for _, src in ipairs(data.sources or {}) do
                        local file = src.path:sub(1, 1) == "/" and src.path or model.paths.source .. "/" .. src.path
                        sources[vim.fs.abspath(file)] = true
                    end
                    entries[#entries + 1] = {
                        name = entry.name,
                        config = cfg.name,
                        sources = sources,
                        file = path:sub(1, 1) == "/" and path or ctx.dir .. "/" .. path,
                    }
                end
            end
        end
        cached = { index = index, stat = stat, root = ctx.root, entries = entries }
        models.put(ctx.dir, cached)
    end
    local result = {}
    for _, t in ipairs(cached.entries) do
        if not only_source or t.sources[ctx.file] then
            result[#result + 1] = { name = t.name, config = t.config, file = t.file }
        end
    end
    return result
end

return M
