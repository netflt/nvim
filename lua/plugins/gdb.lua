return {
    "sakhnik/nvim-gdb",
    -- Load the debugger only on a launch command or a debugging shortcut.
    lazy = true,
    cmd = { "GdbLaunch", "GdbStartSingle", "GdbStart", "GdbStartLLDB", "GdbStartPDB", "GdbStartBashDB", "GdbStartRR" },
    keys = {
        { "<leader>dg", desc = "GDB · Start GDB or toggle single-key mode" },
        { "<leader>dm", desc = "GDB · Toggle breakpoint" },
        { "<leader>ds", desc = "GDB · Set executable and arguments" },
        { "<leader>da", desc = "GDB · Edit the last launch command" },
        { "<leader>dd", desc = "GDB · Start with custom options and single-key mode" },
        -- nvim-gdb supplies these launch mappings after it loads.
        "<leader>dl",
        "<leader>dp",
        "<leader>db",
        "<leader>dr",
    },
    config = function() require("ide.gdb").setup() end,
}
