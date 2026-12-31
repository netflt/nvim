-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- Add any additional keymaps here

local map = vim.api.nvim_set_keymap

-- 复用 opt 参数
local opt = { noremap = true, silent = true }
-- windows 分屏快捷键
map("n", "<leader>sv", ":vsp<CR>", opt)
map("n", "<leader>sh", ":sp<CR>", opt)
-- 关闭当前
map("n", "<leader>sc", "<C-w>c", opt)
-- 关闭其他
map("n", "<leader>so", "<C-w>o", opt)

-- Shift + hl  左右窗口之间跳转
map("n", "H", "<C-w>h", opt)
map("n", "L", "<C-w>l", opt)
-- 左右Tab切换
map("n", ";", ":BufferLineCyclePrev<CR>", opt)
map("n", "'", ":BufferLineCycleNext<CR>", opt)

-- 跳到行首行尾
map('n', '<C-h>', '^', opt)
map('n', '<C-l>', 'g_', opt)

map("i", "<C-h>", "<ESC>I", opt)
map("i", "<C-l>", "<ESC>A", opt)

-- 快速滚动
map("n", "<C-k>", "9k", opt)
map("n", "<C-j>", "9j", opt)

-- visual模式下缩进代码
map("v", "<", "<gv", opt)
map("v", ">", ">gv", opt)

-- 上下移动选中文本
map("v", "J", ":move '>+1<CR>gv-gv", opt)
map("v", "K", ":move '<-2<CR>gv-gv", opt)

map("n", "<leader>tt", "<cmd>split <bar> terminal<CR>", opt)
-- 退出
map("n", "q", ":q<CR>", opt)
map("n", "Q", "<cmd>confirm qall<CR>", opt)

vim.api.nvim_create_user_command("CppBuildDir", function(opts)
    require("config.cpp_project").select(opts.fargs[1] or "")
end, { nargs = "?", complete = "dir", desc = "选择当前工程的编译数据库目录，留空恢复自动查找" })

vim.api.nvim_create_user_command("CppSanitize", function(opts)
    require("config.cpp_tasks").sanitize(opts.fargs)
end, { nargs = "*", desc = "在独立目录构建 ASan + UBSan 目标" })

require("ide.commands")

local function task(key, action, description)
    vim.keymap.set("n", "<leader>c" .. key, action, { desc = description })
end
task("D", function() require("config.cpp_tasks").debug() end, "构建后进入 GDB")
task("U", function() require("config.cpp_tasks").retest() end, "重跑失败的 CTest")
task("t", function() require("config.cpp_tasks").test(false) end, "运行光标所在 GoogleTest")
task("T", function() require("config.cpp_tasks").test(true) end, "调试光标所在 GoogleTest")
task("L", function() require("config.cpp_tasks").debug_failed() end, "调试上次失败的 GoogleTest")

-- Ask Git for just the selected line. No full-buffer blame or private plugin cache.
local function show_commit(history)
    local api = vim.api
    local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
    local file, line, tick = api.nvim_buf_get_name(buf), vim.fn.line("."), vim.b.changedtick
    if file == "" or vim.bo.buftype ~= "" or vim.bo.filetype == "bigfile" then
        return vim.notify("请在普通源码文件中查看提交", vim.log.levels.WARN)
    end
    local args = { "git", "blame", "--line-porcelain", "-L", line .. "," .. line }
    local opts = { cwd = vim.fs.dirname(file), text = true }
    if vim.bo.modified then
        vim.list_extend(args, { "--contents", "-" })
        opts.stdin = api.nvim_buf_get_lines(buf, 0, -1, false)
    end
    vim.list_extend(args, { "--", vim.fs.basename(file) })
    vim.system(args, opts, vim.schedule_wrap(function(result)
        if api.nvim_get_current_win() ~= win or api.nvim_get_current_buf() ~= buf
            or vim.b.changedtick ~= tick or vim.fn.line(".") ~= line then return end
        local sha = result.code == 0 and result.stdout:match("^(%x+)")
        if not sha or sha:match("^0+$") then
            return vim.notify("此行尚无可查看的 Git 提交", vim.log.levels.INFO)
        end
        vim.cmd(history and ("DiffviewFileHistory % --range=" .. sha) or ("DiffviewOpen " .. sha .. "^!"))
    end))
end

map("n", "go", "<cmd>DiffviewClose<CR>", opt)
map("n", "gh", "<cmd>DiffviewOpen<CR>", opt)
vim.keymap.set("n", "gb", function() show_commit(true) end, { desc = "当前行的文件历史" })
vim.keymap.set("n", "gB", function() show_commit(false) end, { desc = "当前行的提交差异" })

vim.api.nvim_create_user_command("FindAll", function()
    require("config.search").open_all("files")
end, { desc = "查找工程文件，含构建目录及忽略文件" })
vim.api.nvim_create_user_command("GrepAll", function()
    require("config.search").open_all("grep")
end, { desc = "搜索工程内容，含构建目录及忽略文件" })
