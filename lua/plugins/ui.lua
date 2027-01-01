return {
    {
        "EdenEast/nightfox.nvim",
        lazy = true,
        opts = function() return require("config.colors") end,
    },
    { "nvim-tree/nvim-web-devicons", lazy = true },
    {
        "folke/snacks.nvim",
        opts = {
            -- Preview local images on open. Leave document links and code blocks untouched.
            image = {
                enabled = true,
                formats = { "png", "jpg", "jpeg", "webp" },
                doc = { enabled = false },
                math = { enabled = false },
            },
            -- Avoid the extra syntax pass and redraw before FileType.
            quickfile = { enabled = false },
            notifier = { refresh = 100 },
            scope = {
                treesitter = { enabled = false },
                filter = function(buf) return vim.bo[buf].buftype == "" and vim.bo[buf].filetype ~= "bigfile" end,
            },
            scroll = { enabled = false },
            indent = { animate = { enabled = false } },
            -- Document highlights are requested on CursorHold in editor.references.
            words = { enabled = false },
            bigfile = {
                enabled = true,
                setup = function(ctx)
                    local buf = ctx.buf
                    vim.b[buf].snacks_indent = false
                    vim.b[buf].completion = false
                    vim.bo[buf].syntax = ""
                    vim.bo[buf].synmaxcol = 160
                    vim.opt_local.foldmethod = "manual"
                    vim.opt_local.foldexpr = "0"
                    vim.opt_local.spell = false
                end,
            },
        },
    },
    {
        "nvim-lualine/lualine.nvim",
        opts = function(_, opts)
            opts.options.refresh = { refresh_time = 80, statusline = 2000 }
            table.insert(opts.sections.lualine_c, {
                function()
                    local project = package.loaded["ide.project.workspace"]
                    return project and project.status() or ""
                end,
                cond = function() return vim.o.columns >= 110 end,
            })
        end,
    },
    {
        "folke/noice.nvim",
        event = "VeryLazy",
        opts = {
            throttle = 80,
            lsp = { progress = { enabled = false } },
            presets = { bottom_search = false },
        },
    },
    {
        "akinsho/bufferline.nvim",
        event = function() return { "LazyFile", "BufAdd", "SessionLoadPost" } end,
        cmd = { "BufferLineCyclePrev", "BufferLineCycleNext" },
    },
    { "folke/which-key.nvim", event = "VeryLazy", opts = { preset = "classic" } },
}
