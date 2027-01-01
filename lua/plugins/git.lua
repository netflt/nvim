return {
    {
        "sindrets/diffview.nvim",
        cmd = {
            "DiffviewOpen",
            "DiffviewFileHistory",
            "DiffviewClose",
            "DiffviewFocusFiles",
            "DiffviewToggleFiles",
            "DiffviewRefresh",
            "DiffviewLog",
        },
        opts = {
            -- Keep diagnostics out of both kinds of diff buffers.
            view = {
                default = { disable_diagnostics = true },
                file_history = { disable_diagnostics = true },
            },
        },
    },
    {
        "lewis6991/gitsigns.nvim",
        version = false,
        opts = {
            signcolumn = true,
            current_line_blame = false, -- Toggle with `:Gitsigns toggle_current_line_blame`
            current_line_blame_opts = {
                virt_text = true,
                virt_text_pos = "eol", -- 'eol' | 'overlay' | 'right_align'
                delay = 700,
                ignore_whitespace = false,
                virt_text_priority = 100,
                use_focus = true,
            },
            current_line_blame_formatter = "     [<author>] • <author_time:%R>, <summary>",
            current_line_blame_formatter_nc = "     <Not Committed Yet !>",
        },
        config = function(_, opts)
            local attach = opts.on_attach
            local moves = { ["]h"] = "<leader>gj", ["[h"] = "<leader>gk" }
            opts.on_attach = function(buf)
                if vim.bo[buf].filetype == "bigfile" then return false end
                local result = attach and attach(buf)
                if result == false then return false end
                -- Keep LazyVim's native diff navigation and Gitsigns callbacks.
                for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
                    local key = moves[map.lhs]
                    if key then
                        vim.keymap.del("n", map.lhs, { buffer = buf })
                        vim.keymap.set("n", key, map.callback or map.rhs, { buffer = buf, desc = map.desc })
                    end
                end
                return result
            end
            require("gitsigns").setup(opts)
            vim.api.nvim_command("highlight! link GitSignsCurrentLineBlame Comment")
        end,
    },
}
