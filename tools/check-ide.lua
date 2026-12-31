-- nvim -l ~/.config/nvim/tools/check-ide.lua
-- Real CMake + CTest and Neovim process tests, with no project or plugin writes.
local api = vim.api
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p", 448)
vim.env.XDG_STATE_HOME = dir .. "/state"
local config = vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(debug.getinfo(1, "S").source:sub(2))))
vim.opt.rtp:prepend(config)
local function check()
    local root = dir .. "/test project"
    local other = dir .. "/second"
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(other, "p")
    vim.fn.writefile({
        "cmake_minimum_required(VERSION 3.21)",
        "project(smoke LANGUAGES CXX)",
        "add_executable(driver main.cpp)",
        "enable_testing()",
        'add_test(NAME "a.case+1" COMMAND driver)',
        'add_test(NAME aXcase11 COMMAND driver fail)',
    }, root .. "/CMakeLists.txt")
    vim.fn.writefile({ "int main(int n, char**) { return n > 1; }" }, root .. "/main.cpp")
    vim.cmd("cd " .. vim.fn.fnameescape(root))
    vim.cmd("edit main.cpp")
    require("ide.commands")
    local p = require("config.cpp_project")
    local tasks = require("ide.tasks")
    local state = require("ide.state")
    assert(vim.startswith(vim.fn.stdpath("state"), dir .. "/"))
    local function wait(fn) assert(vim.wait(15000, fn, 15), "timeout") end
    local function idle() wait(function() return not tasks.active(root) end) end
    assert(p.current() == root)
    vim.cmd("ProjectProfile Debug")
    idle()
    local build = root .. "/build/Debug"
    assert(p.directory(root) == build and p.build(root) == build)
    vim.cmd("ProjectTarget driver")
    vim.cmd("ProjectArgs hello")
    assert(state.read(root, "profile").target == "driver")
    assert(state.read(root, "profile").args[1] == "hello")
    assert(p.profile(other).dir == nil)
    vim.cmd("ProjectBuild")
    idle()
    assert(vim.fn.executable(build .. "/driver") == 1)
    vim.cmd("TestExplorer")
    idle()
    assert(vim.fn.getline(4):find("a.case+1", 1, true))
    vim.fn.maparg("<CR>", "n", false, true).callback()
    wait(function() return state.read(build, "results")["a.case+1"] ~= nil end)
    local results = state.read(build, "results")
    assert(results["a.case+1"].status == "passed" and not results.aXcase11)
    vim.cmd("TestAll")
    wait(function() return state.read(build, "results").aXcase11 ~= nil end)
    assert(state.read(build, "results").aXcase11.status == "failed")
    assert(vim.bo.buftype == "quickfix")
    vim.cmd.cclose()
    vim.cmd.close()
    local ended = false
    tasks.run({ root = root }, { "sleep", "60" }, function() error("cancelled callback") end)
    local job = tasks.active(root)
    tasks.run({ root = other }, { "printf", "%s", "a b" }, function(ok, output)
        ended = ok and output == "a b"
    end)
    tasks.cancel(root)
    wait(function() return ended and not tasks.active(root) end)
    assert(job.status == "已取消")
    local bounded
    tasks.run({ root = root }, { "python3", "-c", "print('x\\n'*400000)" }, function(ok, log, truncated)
        bounded = ok and truncated and #log <= 512 * 1024
    end)
    idle()
    assert(bounded)
    local panel = { buf = api.nvim_create_buf(false, true), win = api.nvim_get_current_win() }
    api.nvim_win_set_buf(panel.win, panel.buf)
    local vars = require("config.gdb_vars")
    vars.setup(panel)
    local function render(n)
        vars.render(panel, { { command = "info locals", value = "n = " .. n ..
            "\nv = std::vector of length 1, capacity 4 = {\n [0] = 8\n}" } })
    end
    render(1)
    assert(vim.fn.foldclosed(4) == 4 and not vim.fn.getline(1):find("容量"))
    render(2)
    assert(panel.items[2].hl == "DiffText" and panel.items[3].value == "vector")
    render(2)
    assert(panel.items[2].hl == "Number")
    vim.cmd("cd " .. vim.fn.fnameescape(config))
end
local ok, err = xpcall(check, debug.traceback)
vim.fn.delete(dir, "rf")
if not ok then error(err) end
print("IDE smoke tests passed")
