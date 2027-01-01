-- Share directory filters with Neo-tree. Keep dotfiles such as .config visible.
local M = {
    dir_names = { "build", "CMakeFiles", "node_modules", "__pycache__", ".venv", ".cache", "dist", "target" },
    dir_globs = { "cmake-build-*" },
}

function M.options(all)
    local dirs = { ".git" }
    if not all then
        vim.list_extend(dirs, M.dir_names)
        vim.list_extend(dirs, M.dir_globs)
    end
    local rg, fd, find, grep = {}, {}, {}, {}
    for _, dir in ipairs(dirs) do
        local name = vim.fn.shellescape(dir)
        table.insert(rg, "-g " .. vim.fn.shellescape("!" .. dir .. "/"))
        table.insert(fd, "--exclude " .. name)
        table.insert(find, "-name " .. name)
        table.insert(grep, "--exclude-dir=" .. name)
    end

    local globs = table.concat(rg, " ")
    if all then globs = globs .. " --no-ignore --hidden" end
    return {
        files = {
            rg_opts = "--color=never --files " .. globs,
            fd_opts = "--color=never --type f --type l " .. table.concat(fd, " ") .. (all and " --no-ignore" or ""),
            find_opts = [[\( -type d \( ]] .. table.concat(find, " -o ") .. [[ \) -prune \) -o -type f -print]],
        },
        grep = {
            rg_opts = "--column --line-number --no-heading --color=always --smart-case --max-columns=4096 "
                .. globs
                .. " -e",
            grep_opts = "--binary-files=without-match --line-number --recursive --color=always --perl-regexp "
                .. table.concat(grep, " ")
                .. " -e",
        },
    }
end

function M.open_all(picker)
    local opts = M.options(true)[picker]
    opts.cwd = LazyVim.root()
    local fzf = require("fzf-lua")
    if picker == "files" then return fzf.files(opts) end
    return fzf.live_grep(opts)
end

return M
