-- Adapter for nvim-gdb's per-tab sessions and its Python dispatch hook.
local api = vim.api
local M = { busy_reply = "[GDB busy]" }

function M.notify(text) vim.notify(text, vim.log.levels.WARN, { title = "GDB" }) end

function M.current() return require("nvimgdb").apps[api.nvim_get_current_tabpage()] end

-- Install the dispatcher before nvim-gdb starts its Python receiver thread.
-- Only the per-session init file is changed, leaving the plugin and ~/.gdbinit alone.
function M.setup_dispatch()
    local backend = require("nvimgdb.backend.gdb")
    if backend.cpp_dispatch then return end
    local launch = backend.get_launch_cmd
    local script = vim.fn.stdpath("config") .. "/scripts/gdb/nvim_dispatch.py"
    function backend.get_launch_cmd(client_cmd, tmp_dir, proxy_addr)
        local cmd = launch(client_cmd, tmp_dir, proxy_addr)
        local path = tmp_dir .. "/gdb_init"
        local lines = vim.fn.readfile(path)
        for i, line in ipairs(lines) do
            if line == "nvim-gdb-init " .. proxy_addr then
                lines[i] = ("python _nvimgdb_start(init, %s, %s)"):format(
                    vim.json.encode(proxy_addr),
                    vim.json.encode(M.busy_reply)
                )
                table.insert(lines, i, "source " .. script)
                assert(vim.fn.writefile(lines, path) == 0, "Could not write " .. path)
                backend.cpp_variables = true
                return cmd
            end
        end
        backend.cpp_variables = false
        M.notify("The nvim-gdb startup script has changed. GDB main-thread dispatch is disabled.")
        return cmd
    end
    backend.cpp_dispatch = true
end

-- nvim-gdb cf00140 runs an unqualified :bw! in its interactive on_exit.
-- Keep that branch inactive. Clean up the owning app after TermClose instead.
function M.attach(app, tab)
    -- Drop the plugin defaults before it installs source and terminal maps.
    local keys = app.config.config
    keys.key_continue, keys.key_breakpoint = nil, nil

    local client = app.client
    local interacted = client.has_interacted
    client.has_interacted = false
    function client:mark_has_interacted() interacted = true end
    api.nvim_create_autocmd("TermClose", {
        buffer = client:get_client_buf(),
        once = true,
        callback = function()
            if not interacted or vim.v.event.status ~= 0 then return end
            vim.schedule(function()
                local gdb = require("nvimgdb")
                if gdb.apps[tab] ~= app then return end
                local win = app:get_win().jump_win
                if win and api.nvim_win_is_valid(win) and api.nvim_win_get_tabpage(win) == tab then
                    api.nvim_win_call(win, function() gdb.cleanup(tab) end)
                else
                    gdb.cleanup(tab)
                end
            end)
        end,
    })

    -- Upstream also force-deletes files it opened during stepping.
    local source = app:get_win()
    local cleanup = source.cleanup
    function source:cleanup()
        for buf in pairs(self.buffers) do
            if not api.nvim_buf_is_valid(buf) or vim.bo[buf].modified then self.buffers[buf] = nil end
        end
        -- A second debugger can own a new tab. Keep it if closing it would
        -- force a modified source out of its last window.
        if app.tabpage_created and api.nvim_tabpage_is_valid(tab) then
            for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
                local buf = api.nvim_win_get_buf(win)
                if vim.bo[buf].buftype == "" and vim.bo[buf].modified then app.tabpage_created = false end
            end
        end
        cleanup(self)
    end
end

return M
