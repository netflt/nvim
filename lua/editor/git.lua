local M = {}

-- Ask Git for just the selected line. No full-buffer blame or private plugin cache.
function M.show_commit(history)
    local api = vim.api
    local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
    local file, line, tick = api.nvim_buf_get_name(buf), vim.fn.line("."), vim.b.changedtick
    if file == "" or vim.bo.buftype ~= "" or vim.bo.filetype == "bigfile" then
        return vim.notify("Open a regular source file to inspect a commit.", vim.log.levels.WARN)
    end
    local args = { "git", "blame", "--line-porcelain", "-L", line .. "," .. line }
    local opts = { cwd = vim.fs.dirname(file), text = true }
    if vim.bo.modified then
        vim.list_extend(args, { "--contents", "-" })
        opts.stdin = api.nvim_buf_get_lines(buf, 0, -1, false)
    end
    vim.list_extend(args, { "--", vim.fs.basename(file) })
    vim.system(
        args,
        opts,
        vim.schedule_wrap(function(result)
            if
                api.nvim_get_current_win() ~= win
                or api.nvim_get_current_buf() ~= buf
                or vim.b.changedtick ~= tick
                or vim.fn.line(".") ~= line
            then
                return
            end
            local sha = result.code == 0 and result.stdout:match("^(%x+)")
            if not sha or sha:match("^0+$") then
                return vim.notify("No Git commit found for this line.", vim.log.levels.INFO)
            end
            vim.cmd(history and ("DiffviewFileHistory % --range=" .. sha) or ("DiffviewOpen " .. sha .. "^!"))
        end)
    )
end

return M
