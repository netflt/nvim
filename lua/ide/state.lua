-- Private, data-only state per workspace. Never evaluate a file from the checkout.
local M = {}
local dir = vim.fn.stdpath("state") .. "/ide"
local function path(root, key) return dir .. "/" .. vim.fn.sha256(root) .. "-" .. key .. ".json" end

function M.read(root, key)
    local file = path(root, key)
    if vim.fn.filereadable(file) == 0 then return {} end
    local ok, data = pcall(function() return vim.json.decode(table.concat(vim.fn.readfile(file), "\n")) end)
    if ok and type(data) == "table" then return data end
    vim.notify("Could not read " .. file, vim.log.levels.WARN)
    return {}
end

function M.write(root, key, data)
    vim.fn.mkdir(dir, "p", 448)
    local file = path(root, key)
    local tmp = file .. "." .. vim.fn.getpid()
    if vim.fn.writefile({ vim.json.encode(data) }, tmp) ~= 0 or vim.fn.rename(tmp, file) ~= 0 then
        vim.fn.delete(tmp)
        error("Could not write " .. file)
    end
end

return M
