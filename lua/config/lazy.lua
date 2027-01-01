local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
local entry = lazypath .. "/lua/lazy/init.lua"
if not vim.uv.fs_stat(entry) then
    local reason = "lazy.nvim is missing"
    if vim.uv.fs_stat(lazypath) then
        reason = "Incomplete installation at " .. lazypath
    elseif vim.fn.executable("git") == 1 and vim.env.NVIM_OFFLINE ~= "1" then
        local repo = "https://github.com/folke/lazy.nvim.git"
        local tmp
        local ok, result = pcall(function()
            vim.fn.mkdir(vim.fs.dirname(lazypath), "p")
            tmp = assert(vim.uv.fs_mkdtemp(lazypath .. ".install-XXXXXX"))
            return vim.system(
                { "git", "clone", "--filter=blob:none", "--branch=stable", repo, tmp },
                { env = { GIT_TERMINAL_PROMPT = "0" }, text = true }
            ):wait(15000)
        end)
        if ok and result.code == 0 then
            local installed, err = vim.uv.fs_rename(tmp, lazypath)
            if not installed then reason = err end
        else
            reason = ok and (result.stderr or "Git clone failed") or tostring(result)
        end
        if tmp and vim.uv.fs_stat(tmp) then vim.fn.delete(tmp, "rf") end
    end
    if not vim.uv.fs_stat(entry) then
        vim.opt.undofile = true
        vim.opt.number = true
        vim.cmd("filetype plugin indent on")
        vim.cmd("syntax enable")
        vim.notify("Basic editing mode · " .. reason, vim.log.levels.WARN)
        return false
    end
end
vim.opt.rtp:prepend(lazypath)

local colorscheme = "terafox"
require("lazy").setup({
    spec = {
        {
            "LazyVim/LazyVim",
            version = "*",
            opts = { colorscheme = colorscheme },
            import = "lazyvim.plugins",
        },
        { import = "plugins" },
    },

    defaults = { lazy = false, version = "*" },
    install = { colorscheme = { colorscheme } },
    checker = { enabled = false, notify = false },
    -- Do not poll all plugin specs every two seconds while editing.
    change_detection = { enabled = false },
    performance = {
        rtp = {
            disabled_plugins = { "gzip", "tarPlugin", "tohtml", "tutor", "zipPlugin" },
        },
    },
})
