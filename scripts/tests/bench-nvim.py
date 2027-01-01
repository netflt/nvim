#!/usr/bin/env python3
"""Compare an empty Neovim session with a text file under a Linux PTY."""

import argparse
import json
import os
import warnings
from pathlib import Path
from statistics import median
import subprocess
import tempfile

PROBE = r"""
local api, uv = vim.api, vim.uv
local start = uv.hrtime()
local function ms() return (uv.hrtime() - start) / 1e6 end
local result = {}
api.nvim_create_autocmd("LspAttach", {
    callback = function(ev)
        local c = vim.lsp.get_client_by_id(ev.data.client_id)
        if c and c.name == "clangd" and not result.clangd_attach_ms then result.clangd_attach_ms = ms() end
    end,
})
local has_file = (vim.env.PROBE_FILE or "") ~= ""
api.nvim_create_autocmd("DiagnosticChanged", {
    once = true, callback = function() result.diagnostic_ms = ms() end,
})
api.nvim_create_autocmd("User", {
    pattern = "VeryLazy", once = true,
    callback = function()
        vim.schedule(function()
            result.ready_ms = ms()
            if package.loaded.persistence then require("persistence").stop() end
            pcall(api.nvim_clear_autocmds, { event = "VimLeavePre", group = "cmaketools" })
            local idle_start, cpu_start = ms(), os.clock()
            vim.defer_fn(function()
                if not has_file and vim.env.PROBE_IDLE then
                    result.idle_cpu_ms_per_s = (os.clock() - cpu_start) * 1000000 / (ms() - idle_start)
                end
                result.plugins = require("lazy").stats().loaded
                result.rss_mib = uv.resident_set_memory() / 1048576
                if has_file and vim.bo.buftype == "" then
                    local size, t = api.nvim_buf_line_count(0), ms()
                    for i = 1, 120 do
                        api.nvim_win_set_cursor(0, { (i * 31) % size + 1, 0 })
                        api.nvim_exec_autocmds("CursorMoved", { modeline = false })
                        vim.cmd("redraw")
                    end
                    result.redraw_ms = ms() - t
                end
                if result.clangd_attach_ms then
                    result.clangd_rss_mib = require("ide.stats").clangd_rss()
                end
                result.error = vim.v.errmsg
                result.filetype = vim.bo.filetype
                vim.fn.writefile({vim.json.encode(result)}, vim.env.PROBE_OUT)
                vim.cmd("qa!")
            end, has_file and tonumber(vim.env.PROBE_DELAY) or (vim.env.PROBE_IDLE and 5000 or 220))
        end)
    end,
})
"""

def measure(directory, file, delay, idle):
    output = directory / "result.json"
    output.unlink(missing_ok=True)
    env = dict(os.environ, TERM="xterm-256color", XDG_STATE_HOME=str(directory / "state"),
               PROBE_LUA=str(directory / "probe.lua"), PROBE_OUT=str(output), PROBE_FILE=file)
    env["PROBE_DELAY"] = str(delay)
    if idle:
        env["PROBE_IDLE"] = "1"
    else:
        env.pop("PROBE_IDLE", None)
    command = ('stty rows 42 cols 157; exec nvim -n -i NONE --startuptime "$PROBE_OUT.time" '
               '--cmd "lua dofile(vim.env.PROBE_LUA)" ${PROBE_FILE:+"$PROBE_FILE"}')
    subprocess.run(["timeout", "20", "script", "-qefc", command, "/dev/null"],
                   env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, check=True)
    result = json.loads(output.read_text())
    error = result.pop("error")
    filetype = result.pop("filetype")
    # The stock sh.vim silently deletes this helper before redefining it.
    # Neovim 0.11 still records that deletion in v:errmsg, even under --clean.
    if filetype == "sh" and error == "E184: No such user-defined command: ShFoldIfDoFor":
        warnings.warn(f"Shell syntax initialization left v:errmsg set to {error}")
    elif error:
        raise RuntimeError(error)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file", type=Path, help="Text, source, or documentation file")
    parser.add_argument("--runs", type=int, default=7)
    parser.add_argument("--settle-ms", type=int, default=1900, help="Wait before file redraws (default 1900 ms)")
    parser.add_argument("--idle", action="store_true", help="Measure CPU time over 5 s in each blank session")
    args = parser.parse_args()
    if not args.file.is_file() or args.runs < 1:
        parser.error("Provide an existing file and a positive run count.")
    if not 0 <= args.settle_ms <= 10000:
        parser.error("--settle-ms must be between 0 and 10000")
    results = {"blank": [], "file": []}
    with tempfile.TemporaryDirectory(prefix="nvim-bench-") as tmp:
        directory = Path(tmp)
        (directory / "probe.lua").write_text(PROBE)
        for _ in range(args.runs):
            results["blank"].append(measure(directory, "", args.settle_ms, args.idle))
            results["file"].append(measure(directory, str(args.file.resolve()), args.settle_ms, args.idle))
    for case, samples in results.items():
        keys = set.intersection(*(set(r) for r in samples))
        print(case, "median", {k: round(median(r[k] for r in samples), 2) for k in sorted(keys)})


if __name__ == "__main__":
    main()
