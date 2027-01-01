-- One process group per project. Keep a bounded log, refreshing only an open viewer.
local M = {}
local api, uv = vim.api, vim.uv
local jobs, history = {}, {}
local max_bytes = 512 * 1024
local quickfix

local function elapsed(job) return ((job.finish or uv.hrtime()) - job.start) / 1e9 end

local function label(job) return ("%s  %.2fs  %s"):format(job.status, elapsed(job), job.name) end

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
        lines[#lines + 1] = "… Live output limited to the last 64 KiB"
    elseif job.truncated then
        lines[#lines + 1] = "… Log truncated at 512 KiB"
    end
    vim.list_extend(lines, vim.split(output, "\n", { plain = true }))
    vim.bo[buf].modifiable = true
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    if follow then api.nvim_win_set_cursor(win, { #lines, 0 }) end
end

local function show(job)
    if not job then return vim.notify("No tasks recorded for this project.") end
    local viewer = job.buf or job.terminal
    if viewer and vim.fn.bufwinid(viewer) >= 0 then return vim.fn.win_gotoid(vim.fn.bufwinid(viewer)) end
    if job.terminal then
        if not api.nvim_buf_is_valid(job.terminal) then return vim.notify("The program terminal was closed.") end
        vim.cmd("botright 12split")
        api.nvim_win_set_buf(0, job.terminal)
        return
    end
    vim.cmd("botright 14new")
    local b = api.nvim_get_current_buf()
    job.buf = b
    vim.bo[b].buftype, vim.bo[b].bufhidden, vim.bo[b].swapfile = "nofile", "wipe", false
    vim.bo[b].undolevels = -1
    vim.b[b].ide_root = job.root
    vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = b })
    vim.keymap.set("n", "c", function()
        if job.diagnostics then quickfix(job, true) end
    end, { buffer = b, desc = "Show task diagnostics" })
    refresh(job)
end

local function stop(job, signal)
    -- detached=true starts a new session on Linux, including compiler children.
    if job.channel and not job.finish then
        pcall(vim.fn.jobstop, job.channel)
    elseif job.proc and not job.finish then
        if not uv.kill(-job.proc.pid, signal) then job.proc:kill(signal) end
    end
end

function M.cancel(root)
    local job = jobs[root]
    if not job then return vim.notify("No task is running in this project.") end
    job.cancelled = true
    stop(job, 15)
    if job.channel then return end
    vim.defer_fn(function() stop(job, 9) end, 1500)
end

api.nvim_create_autocmd("VimLeavePre", {
    callback = function()
        for _, job in pairs(jobs) do
            stop(job, 9)
        end
    end,
})

quickfix = function(job, open)
    local lines = vim.split(table.concat(job.parts), "\n", { plain = true })
    if #lines > 4000 then lines = vim.list_slice(lines, #lines - 3999) end
    -- Seed errorformat's directory stack without changing any window's cwd.
    table.insert(lines, 1, "IDE task directory " .. job.cwd)
    local items = vim.fn.getqflist({
        lines = lines,
        efm = "%DIDE task directory %f,%f:%l: Failure," .. job.efm,
    }).items
    table.remove(items, 1)
    vim.fn.setqflist({}, " ", { title = label(job), items = items })
    if not open then return end
    vim.cmd("botright copen")
    vim.b.ide_root = job.root
    for i, entry in ipairs(items) do
        if entry.valid == 1 and entry.bufnr > 0 and entry.lnum > 0 then
            vim.cmd("silent! cc " .. i)
            break
        end
    end
end

local function record(job)
    local root = job.root
    jobs[root] = job
    local list = history[root] or {}
    history[root] = list
    table.insert(list, 1, job)
    if #list > 12 then table.remove(list) end
end

function M.terminal(ctx, argv)
    if jobs[ctx.root] then return vim.notify("A task is already running.", vim.log.levels.WARN) end
    if vim.fn.executable(argv[1]) ~= 1 then return vim.notify("Cannot run " .. argv[1], vim.log.levels.WARN) end
    vim.cmd("botright 12new")
    vim.b.ide_root = ctx.root
    local job = {
        root = ctx.root,
        cwd = ctx.root,
        dir = ctx.dir,
        argv = argv,
        name = table.concat(argv, " "),
        start = uv.hrtime(),
        status = "Running",
        terminal = api.nvim_get_current_buf(),
    }
    local ok, channel = pcall(vim.fn.jobstart, argv, {
        cwd = ctx.root,
        term = true,
        on_exit = vim.schedule_wrap(function(_, code)
            if jobs[ctx.root] == job then jobs[ctx.root] = nil end
            job.finish = uv.hrtime()
            job.status = job.cancelled and "Canceled" or code == 0 and "Succeeded" or ("Failed (exit " .. code .. ")")
            vim.cmd.redrawstatus()
        end),
    })
    if not ok or channel <= 0 then
        vim.cmd.close()
        return vim.notify("Could not start program · " .. tostring(channel), vim.log.levels.ERROR)
    end
    job.channel = channel
    record(job)
    vim.cmd.startinsert()
end

function M.run(ctx, argv, done, opts)
    opts = opts or {}
    local root = ctx.root
    if jobs[root] then
        vim.notify("A task is already running. Use :TaskLog to view it or :TaskStop to cancel it.", vim.log.levels.WARN)
        return
    end
    local cwd = opts.cwd or root
    if argv[1]:find("/", 1, true) and argv[1]:sub(1, 1) ~= "/" then
        argv = vim.list_slice(argv)
        argv[1] = cwd .. "/" .. argv[1]
    end
    if vim.fn.executable(argv[1]) ~= 1 then
        vim.notify("Command not found · " .. argv[1], vim.log.levels.WARN)
        return
    end
    local job = {
        root = root,
        cwd = cwd,
        dir = ctx.dir,
        tab = ctx.tab or api.nvim_get_current_tabpage(),
        efm = vim.o.errorformat,
        argv = argv,
        name = opts.name or table.concat(argv, " "),
        start = uv.hrtime(),
        status = "Running",
        parts = {},
        bytes = 0,
    }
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
    -- Structured consumers need clean stdout. The bounded task log still
    -- includes both streams, even when a tool writes warnings to stderr.
    local stdout, bytes = {}, 0
    local function capture(err, data)
        output(err, data)
        if not data then return end
        bytes = bytes + #data
        if bytes <= max_bytes then stdout[#stdout + 1] = data end
    end
    local function finish(result)
        jobs[root], job.finish, job.proc = nil, uv.hrtime(), nil
        local ok = result.code == 0 and result.signal == 0
        job.status = job.cancelled and "Canceled" or ok and "Succeeded" or ("Failed (exit " .. result.code .. ")")
        refresh(job)
        local text = table.concat(job.parts)
        job.diagnostics = not job.cancelled
            and not opts.quiet
            and (not ok or (opts.warnings and text:match(":%d+:%d+: warning:")))
        if
            job.diagnostics
            and job.tab == api.nvim_get_current_tabpage()
            and require("ide.project.workspace").current() == job.root
        then
            quickfix(job, not ok)
        end
        vim.notify(label(job), (ok or job.cancelled) and vim.log.levels.INFO or vim.log.levels.WARN)
        if done and not job.cancelled then
            if opts.stdout_only then
                done(ok, table.concat(stdout), bytes > max_bytes)
            else
                done(ok, text, job.truncated)
            end
        end
    end
    local ok, proc = pcall(vim.system, argv, {
        cwd = job.cwd,
        text = true,
        detach = true,
        stdout = opts.stdout_only and capture or output,
        stderr = output,
    }, vim.schedule_wrap(finish))
    if not ok then return vim.notify(tostring(proc), vim.log.levels.ERROR) end
    job.proc, job.repeat_task = proc, opts.repeat_task
    record(job)
    vim.notify(job.name .. "  ·  :TaskLog")
end

function M.active(root) return jobs[root] end
function M.count() return vim.tbl_count(jobs) end

function M.command(cmd, opts)
    local root = require("ide.project.workspace").current()
    local list = history[root] or {}
    if cmd == "TaskRun" then return M.run({ root = root }, opts.fargs) end
    if cmd == "TaskStop" then return M.cancel(root) end
    if cmd == "TaskLog" then return show(list[1]) end
    if #list == 0 then return vim.notify("No tasks recorded for this project.") end
    if cmd == "TaskRepeat" then
        local last = list[1]
        local argv = vim.list_slice(last.argv)
        if last.dir then
            local cmake = require("ide.project.cmake")
            if not cmake.owns(root, last.dir) then
                return vim.notify("The task's build directory no longer belongs to this project.", vim.log.levels.WARN)
            end
            if argv[1] == "cmake" and argv[2] == "--build" then
                if not cmake.owns(root, argv[3]) then
                    return vim.notify("Check the build directory before repeating this task.", vim.log.levels.WARN)
                end
                if not require("ide.project.build").ensure_saved(root) then return end
            end
        end
        if last.repeat_task then return last.repeat_task() end
        if last.terminal then return M.terminal({ root = root, dir = last.dir }, argv) end
        return M.run({ root = root, dir = last.dir }, argv, nil, { cwd = last.cwd })
    end
    vim.ui.select(list, { prompt = "Task history", format_item = label }, function(job)
        if job then show(job) end
    end)
end

return M
