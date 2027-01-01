local M = {}
local function warn(s) vim.notify(s, vim.log.levels.WARN) end

local function history()
    local buf = vim.api.nvim_get_current_buf()
    local entries = {}
    local function collect(nodes)
        for _, node in ipairs(nodes) do
            entries[#entries + 1] = node
            if node.alt then collect(node.alt) end
        end
    end
    collect(vim.fn.undotree().entries)
    if #entries == 0 then return warn("No undo history for this file.") end
    table.sort(entries, function(a, b) return a.seq > b.seq end)
    local tick = vim.b.changedtick
    vim.ui.select(entries, {
        prompt = "Restore a revision in the buffer only",
        format_item = function(v) return os.date("%F %T", v.time) .. "  #" .. v.seq .. (v.save and "  Saved" or "") end,
    }, function(v)
        if not v then return end
        if vim.api.nvim_get_current_buf() ~= buf or vim.b.changedtick ~= tick then
            return warn("The active file or its contents changed.")
        end
        vim.cmd("undo " .. v.seq)
    end)
end

function M.command(cmd, o)
    if cmd == "LocalHistory" then return history() end
    local p = require("ide.project.workspace")
    local root = p.current()
    if cmd == "IDEGit" then
        if vim.fn.executable("lazygit") == 0 then return warn("LazyGit was not found on PATH.") end
        return Snacks.lazygit({ cwd = root })
    end
    local tasks = require("ide.tasks")
    if cmd == "CppAnalyze" then
        local dir = p.database_dir(root)
        if not dir then return warn("Select a compilation database first.") end
        if vim.bo.modified or not vim.tbl_contains({ "c", "cpp" }, vim.bo.filetype) then
            return warn("Open and save a C or C++ file first.")
        end
        local argv = { "clang-tidy", "-p", dir, vim.api.nvim_buf_get_name(0) }
        return tasks.run({ root = root }, argv, nil, { warnings = true })
    end
    local cpp = require("ide.project.build")
    local ctx = cpp.context()
    if not ctx then return end
    if cmd == "CppCoverage" then
        local dir = o.args ~= "" and vim.fn.fnamemodify(o.args, ":p") or ctx.dir
        if vim.fn.isdirectory(dir) ~= 1 then return warn("Coverage data directory not found.") end
        return tasks.run(ctx, { "gcovr", "--root", root, "--print-summary", dir })
    end
    if vim.fn.executable("gprofng") == 0 then return warn("Install GNU gprofng to profile this target.") end
    cpp.choose(ctx, false, function(t, args)
        cpp.run(ctx, t, function()
            local dir = vim.fn.stdpath("state") .. "/ide/profiles"
            vim.fn.mkdir(dir, "p", 448)
            local output = ("%s/%d-%d.er"):format(dir, vim.fn.getpid(), vim.uv.hrtime())
            local argv = vim.list_extend({ "gprofng", "collect", "app", "-o", output, t.file }, args)
            tasks.run(ctx, argv, function(ok)
                if ok then tasks.run(ctx, { "gprofng", "display", "text", "-functions", output }) end
            end)
        end)
    end)
end
return M
