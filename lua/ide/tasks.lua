-- One process group per project. Keep a bounded log, refreshing only an open viewer.
local M = {}
local api, uv = vim.api, vim.uv
local jobs, history = {}, {}
local max_bytes = 512 * 1024

local function elapsed(job)
    return ((job.finish or uv.hrtime()) - job.start) / 1e9
end

local function label(job)
    return ("%s  %.2fs  %s"):format(job.status, elapsed(job), job.name)
end

local function refresh(job)
    local buf = job.buf
    if not buf or not api.nvim_buf_is_loaded(buf) then return end
    local win = vim.fn.bufwinid(buf)
    if win < 0 then return end
    local follow = api.nvim_win_get_cursor(win)[1] >= api.nvim_buf_line_count(buf) - 1
    local lines = { label(job), job.cwd, table.concat(job.argv, " "):gsub("\n", " "), "" }
    local output = table.concat(job.parts)
    if not job.finish and #output > 65536 then
        output = output:sub(-65536):gsub("^[^\n]*\n", "")
        lines[#lines + 1] = "… 实时预览最近 64 KiB"
    elseif job.truncated then
        lines[#lines + 1] = "… 日志已截断，上限 512 KiB"
    end
    vim.list_extend(lines, vim.split(output, "\n", { plain = true }))
    vim.bo[buf].modifiable = true
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    if follow then api.nvim_win_set_cursor(win, { #lines, 0 }) end
end

local function show(job)
    if not job then return vim.notify("当前工程暂无任务") end
    if job.buf and vim.fn.bufwinid(job.buf) >= 0 then return vim.fn.win_gotoid(vim.fn.bufwinid(job.buf)) end
    vim.cmd("botright 14new")
    local b = api.nvim_get_current_buf()
    job.buf = b
    vim.bo[b].buftype, vim.bo[b].bufhidden, vim.bo[b].swapfile = "nofile", "wipe", false
    vim.bo[b].undolevels = -1
    vim.b[b].ide_root = job.root
    vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = b })
    refresh(job)
end

local function stop(job, signal)
    -- detached=true starts a new session on Linux, including compiler children.
    if job.proc and not job.finish then
        if not uv.kill(-job.proc.pid, signal) then job.proc:kill(signal) end
    end
end

function M.cancel(root)
    local job = jobs[root]
    if not job then return vim.notify("当前工程没有运行中的任务") end
    job.cancelled = true
    stop(job, 15)
    vim.defer_fn(function() stop(job, 9) end, 1500)
end

api.nvim_create_autocmd("VimLeavePre", {
    callback = function() for _, job in pairs(jobs) do stop(job, 9) end end,
})

local function quickfix(job, text)
    local lines = vim.split(text, "\n", { plain = true })
    if #lines > 4000 then lines = vim.list_slice(lines, #lines - 3999) end
    local items = vim.fn.getqflist({
        lines = lines,
        efm = "%f:%l: Failure," .. vim.o.errorformat,
    }).items
    vim.fn.setqflist({}, " ", { title = label(job), items = items })
    if job.tab ~= api.nvim_get_current_tabpage() or require("config.cpp_project").current() ~= job.root then return end
    vim.cmd("botright copen")
    vim.b.ide_root = job.root
    for i, entry in ipairs(items) do
        if entry.valid == 1 and entry.bufnr > 0 and entry.lnum > 0 then
            vim.cmd("silent! cc " .. i)
            break
        end
    end
end

function M.run(ctx, argv, done, opts)
    opts = opts or {}
    local root = ctx.root
    if jobs[root] then
        vim.notify("当前工程已有任务，可用 :TaskLog 查看或 :TaskStop 停止", vim.log.levels.WARN)
        return
    end
    if vim.fn.executable(argv[1]) ~= 1 then
        vim.notify("找不到 " .. argv[1], vim.log.levels.WARN)
        return
    end
    local job = { root = root, cwd = opts.cwd or root, tab = ctx.tab or api.nvim_get_current_tabpage(),
        argv = argv, name = opts.name or table.concat(argv, " "), start = uv.hrtime(),
        status = "运行中", parts = {}, bytes = 0 }
    local function output(err, data)
        data = data or err
        if not data then return end
        job.parts[#job.parts + 1] = data
        job.bytes = job.bytes + #data
        if job.bytes > max_bytes then
            local tail = table.concat(job.parts):sub(-math.floor(max_bytes * 0.8)):gsub("^[^\n]*\n", "")
            job.parts, job.bytes, job.truncated = { tail }, #tail, true
        end
        if job.buf and not job.queued then
            job.queued = true
            vim.schedule(function()
                vim.defer_fn(function()
                    job.queued = nil
                    if not job.finish then refresh(job) end
                end, 150)
            end)
        end
    end
    local function finish(result)
        jobs[root], job.finish, job.proc = nil, uv.hrtime(), nil
        local ok = result.code == 0 and result.signal == 0
        job.status = job.cancelled and "已取消" or ok and "通过" or ("失败 " .. result.code)
        refresh(job)
        local text = table.concat(job.parts)
        if not ok and not job.cancelled and not opts.quiet then quickfix(job, text) end
        vim.notify(label(job), (ok or job.cancelled) and vim.log.levels.INFO or vim.log.levels.WARN)
        if done and not job.cancelled then done(ok, text, job.truncated) end
    end
    local ok, proc = pcall(vim.system, argv, {
        cwd = job.cwd, text = true, detach = true, stdout = output, stderr = output,
    }, vim.schedule_wrap(finish))
    if not ok then return vim.notify(tostring(proc), vim.log.levels.ERROR) end
    job.proc, jobs[root] = proc, job
    local list = history[root] or {}
    history[root] = list
    table.insert(list, 1, job)
    if #list > 12 then table.remove(list) end
    vim.notify(job.name .. "  ·  :TaskLog")
end

function M.active(root) return jobs[root] end

function M.command(cmd, args)
    local root = require("config.cpp_project").current()
    local list = history[root] or {}
    if cmd == "TaskRun" then return M.run({ root = root }, args) end
    if cmd == "TaskStop" then return M.cancel(root) end
    if cmd == "TaskLog" then return show(list[1]) end
    if #list == 0 then return vim.notify("当前工程暂无任务") end
    if cmd == "TaskRepeat" then
        local argv = vim.list_slice(list[1].argv)
        -- A JUnit file belongs to the original Test Explorer invocation.
        if argv[1] == "ctest" and argv[6] == "--output-junit" then
            table.remove(argv, 6)
            table.remove(argv, 6)
        end
        return M.run({ root = root }, argv, nil, { cwd = list[1].cwd })
    end
    vim.ui.select(list, { prompt = "任务历史", format_item = label }, function(job) if job then show(job) end end)
end

return M
