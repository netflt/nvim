-- Keep OSC 52 copy support on terminals that do not answer clipboard reads.
local api = vim.api
local osc52 = require("vim.ui.clipboard.osc52")
local provider = { name = "OSC 52", copy = {}, paste = {} }
local unavailable = {}

local function read(selection, timeout)
    local value
    local id = api.nvim_create_autocmd("TermResponse", {
        callback = function(event)
            local seq = event.data.sequence
            local target, encoded = seq:match("^\027%]52;(%w?);([A-Za-z0-9+/=]*)$")
            if not encoded or (target ~= "" and target ~= selection) then return end
            local ok, decoded = pcall(vim.base64.decode, encoded)
            if ok then value = decoded end
        end,
    })
    local ok, reason = pcall(function()
        api.nvim_chan_send(2, "\027]52;" .. selection .. ";?\027\\")
        local _, code = vim.wait(timeout, function() return value ~= nil end, 10)
        return code
    end)
    api.nvim_del_autocmd(id)
    if ok and reason == -2 then return 0 end -- Ctrl-C cancels the paste.
    if value then return vim.split(value, "\n", { plain = true }) end
end

for reg, selection in pairs({ ["+"] = "c", ["*"] = "p" }) do
    local last, send = {}, osc52.copy(reg)
    provider.copy[reg] = function(lines, kind)
        last = { lines, kind }
        send(lines)
    end
    provider.paste[reg] = function()
        local timeout = tonumber(vim.g.osc52_timeout_ms) or 400
        if timeout > 0 and not unavailable[reg] and #api.nvim_list_uis() > 0 then
            local data = read(selection, timeout)
            if data ~= nil then return data end
            unavailable[reg] = true
            vim.schedule(
                function()
                    vim.notify(
                        "OSC 52 timed out. Register "
                            .. reg
                            .. " will use the last local copy. Run :Osc52Retry to retry clipboard access.",
                        vim.log.levels.WARN
                    )
                end
            )
        end
        return last
    end
end

api.nvim_create_user_command(
    "Osc52Retry",
    function() unavailable = {} end,
    { desc = "Retry terminal clipboard access on the next paste" }
)
return provider
