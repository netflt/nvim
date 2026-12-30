return {
    {
        'rcarriga/nvim-dap-ui',
        enabled = false,
        event = "VeryLazy",
        dependencies = {
            'mfussenegger/nvim-dap',
            'nvim-neotest/nvim-nio',  
        },
        opts = {
            mappings = {
                -- Use a table to apply multiple mappings
                expand = { "<CR>" },
                open = {"o", "<2-LeftMouse>" },
                remove = "d",
                edit = "e",
                repl = "r",
                toggle = "t",
            },
        },
      
        config = function(_, opts)
          local dap, dapui = require 'dap', require 'dapui'
          dap.listeners.before.attach.dapui_config = function()
            dapui.open()
          end
          dap.listeners.before.launch.dapui_config = function()
            dapui.open()
          end
          dap.listeners.before.event_terminated.dapui_config = function()
            dapui.close()
          end
          dap.listeners.before.event_exited.dapui_config = function()
            dapui.close()
          end
          dapui.setup(opts)
        end,
    },
    {
        "mfussenegger/nvim-dap",
        enabled = false,
        event = "VeryLazy",
        keys = {},
        config = function()
            local dap = require("dap")
            dap.adapters.gdb = {
                id = 'gdb',
                type = 'executable',
                command = 'gdb',
                args = {'-i','dap'}
            }
            dap.adapters.lldb = {
                id = 'lldb',
                type = 'executable',
                command = '/opt/homebrew/opt/llvm/bin/lldb-dap',
                name = 'lldb'
            }
           
            --mapping = require("config.keymaps").mapDAP()
            vim.api.nvim_set_hl(0, "red",   { fg = "#ff0000" }) 
            vim.api.nvim_set_hl(0, "green",  { fg = "#9ece6a" }) 
            vim.api.nvim_set_hl(0, "yellow", { fg = "#FFFF00" }) 
            vim.api.nvim_set_hl(0, "orange", { fg = "#f09000" }) 

            vim.fn.sign_define('DapBreakpoint',          { text='󰯰', texthl='orange',   linehl='DapBreakpoint', numhl='DapBreakpoint' })
            vim.fn.sign_define('DapBreakpointCondition', { text='󰯳', texthl='orange',   linehl='DapBreakpoint', numhl='DapBreakpoint' })
            vim.fn.sign_define('DapBreakpointRejected',  { text='󰍷', texthl='red', linehl='DapBreakpoint', numhl='DapBreakpoint' })
            vim.fn.sign_define('DapStopped',             { text='', texthl='yellow',  linehl='DapBreakpoint', numhl='DapBreakpoint' })
            vim.fn.sign_define('DapLogPoint',            { text='', texthl='green', linehl='DapBreakpoint', numhl='DapBreakpoint' })
        end,
    },
    {
        "sakhnik/nvim-gdb",
        -- Load the debugger only on a launch command or a debugging shortcut.
        lazy = true,
        cmd = { "GdbLaunch", "GdbStart", "GdbStartLLDB", "GdbStartPDB", "GdbStartBashDB", "GdbStartRR" },
        keys = {
            { "<leader>dg", desc = "GDB · 启动或切换单键模式" },
            { "<leader>dm", desc = "GDB · 切换断点" },
            { "<F5>", desc = "GDB · 启动 / 继续" },
            { "<F9>", desc = "GDB · 切换断点" },
            { "<leader>ds", desc = "GDB · 指定程序和参数" },
            { "<leader>da", desc = "GDB · 编辑上次启动命令" },
            "<leader>dd", "<leader>dl", "<leader>dp", "<leader>db", "<leader>dr",
        },
        config = function()
            require("config.gdb").setup()
        end,
    }
}
