-- Small, bounded caches. Consumers validate the revision before using a value.
local M = {}

function M.new(limit)
    local data, order = {}, {}
    local function remove(key)
        if data[key] == nil then return end
        data[key] = nil
        for i, k in ipairs(order) do
            if k == key then
                table.remove(order, i)
                break
            end
        end
    end
    local function put(key, value)
        remove(key)
        if #order >= limit then remove(order[1]) end
        order[#order + 1] = key
        data[key] = value
    end
    local function get(key)
        local value = data[key]
        if value ~= nil and key ~= order[#order] then put(key, value) end
        return value
    end
    return { get = get, put = put, remove = remove }
end

function M.same_file(a, b)
    return a
        and b
        and a.dev == b.dev
        and a.ino == b.ino
        and a.size == b.size
        and a.mtime.sec == b.mtime.sec
        and a.mtime.nsec == b.mtime.nsec
        and a.ctime.sec == b.ctime.sec
        and a.ctime.nsec == b.ctime.nsec
end

return M
