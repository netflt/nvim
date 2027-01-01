-- Global mappings. C++ navigation and GDB install their own buffer-local keys.
local function map(mode, key, action) vim.keymap.set(mode, key, action, { silent = true }) end
local function normal(key, action, desc) vim.keymap.set("n", key, action, { desc = desc }) end

-- Windows and buffers
map("n", "<leader>sv", ":vsp<CR>")
map("n", "<leader>sh", ":sp<CR>")
map("n", "<leader>sc", "<C-w>c")
map("n", "<leader>so", "<C-w>o")

map("n", "H", "<C-w>h")
map("n", "L", "<C-w>l")
map("n", ";", ":BufferLineCyclePrev<CR>")
map("n", "'", ":BufferLineCycleNext<CR>")

-- Movement and selections
map("n", "<C-h>", "^")
map("n", "<C-l>", "g_")

map("i", "<C-h>", "<ESC>I")
map("i", "<C-l>", "<ESC>A")

map("n", "<C-k>", "9k")
map("n", "<C-j>", "9j")

map("v", "<", "<gv")
map("v", ">", ">gv")

map("v", "J", ":move '>+1<CR>gv-gv")
map("v", "K", ":move '<-2<CR>gv-gv")

-- Terminal and session
map("n", "<leader>tt", "<cmd>split <bar> terminal<CR>")
map("n", "q", ":q<CR>")
map("n", "Q", "<cmd>confirm qall<CR>")

-- Project actions
normal("<leader>ip", "<cmd>ImagePreview<CR>", "Preview current image")
normal("<leader>dP", "<cmd>DebugProfile<CR>", "Select a debug profile")

local function task(key, action, description) normal("<leader>c" .. key, action, description) end

-- Use the same task manager for shortcuts and :Project* commands.
task("g", function() require("ide.project").generate() end, "Configure the current build")
task("b", function() vim.cmd("ProjectBuild") end, "Build the selected target")
task("i", "<cmd>ProjectInstall<CR>", "Install the current build")
task("R", "<cmd>ProjectRun<CR>", "Run the selected target")
task("E", "<cmd>TestExplorer<CR>", "Browse tests with CTest")
task("p", "<cmd>ProjectProfile<CR>", "Select a build profile")
task("D", function() require("ide.project.build").debug() end, "Build and debug with GDB")
task("U", "<cmd>TestFailed<CR>", "Rerun failed tests with CTest")
task("t", function() require("ide.project.tests").test(false) end, "Run the GoogleTest case under the cursor")
task("T", function() require("ide.project.tests").test(true) end, "Debug the GoogleTest case under the cursor")
task("L", function() require("ide.project.tests").debug_failed() end, "Debug the last failed GoogleTest case")

-- Git
map("n", "go", "<cmd>DiffviewClose<CR>")
map("n", "gh", "<cmd>DiffviewOpen<CR>")
normal("gb", function() require("editor.git").show_commit(true) end, "Show file history for the current line")
normal("gB", function() require("editor.git").show_commit(false) end, "Show the commit diff for the current line")
