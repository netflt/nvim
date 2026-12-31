return {
    {
        'sindrets/diffview.nvim',
        cmd = {
            "DiffviewOpen", "DiffviewFileHistory", "DiffviewClose", "DiffviewFocusFiles",
            "DiffviewToggleFiles", "DiffviewRefresh", "DiffviewLog",
        },
        opts = {
             view = {
                default = {
                    -- Config for changed files, and staged files in diff views.
                    disable_diagnostics = true,  -- Temporarily disable diagnostics for diff buffers while in the view.
                },
                file_history = {
                    -- Config for changed files in file history views.
                    disable_diagnostics = true,  -- Temporarily disable diagnostics for diff buffers while in the view.
                },
            },
        }
    },
    {
        "lewis6991/gitsigns.nvim",
        version = false,
        opts = {
            signcolumn = true,
            current_line_blame = false, -- Toggle with `:Gitsigns toggle_current_line_blame`
            current_line_blame_opts = {
                virt_text = true,
                virt_text_pos = 'eol', -- 'eol' | 'overlay' | 'right_align'
                delay = 700,
                ignore_whitespace = false,
                virt_text_priority = 100,
                use_focus = true,
            },
            current_line_blame_formatter = '     [<author>] • <author_time:%R>, <summary>',
            current_line_blame_formatter_nc = '     <Not Committed Yet !>',
        },
        config = function(_, opts)
            local attach = opts.on_attach
            opts.on_attach = function(buf)
                if vim.bo[buf].filetype == "bigfile" then return false end
                if attach then return attach(buf) end
            end
            require("gitsigns").setup(opts)
            vim.api.nvim_command('highlight! link GitSignsCurrentLineBlame Comment')
        end
    },
}
