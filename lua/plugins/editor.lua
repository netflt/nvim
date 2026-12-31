return {
    {
        "folke/snacks.nvim",
        opts = {
            -- Avoid the extra syntax pass and redraw before FileType.
            quickfile = { enabled = false },
            notifier = { refresh = 100 },
            scope = {
                treesitter = { enabled = false },
                filter = function(buf)
                    return vim.bo[buf].buftype == "" and vim.bo[buf].filetype ~= "bigfile"
                end,
            },
            scroll = { enabled = false },
            indent = { animate = { enabled = false } },
            -- Document highlights are requested on CursorHold in config.references.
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
    { "folke/todo-comments.nvim", opts = { highlight = { exclude = { "bigfile" } } } },
    {
        "nvim-lualine/lualine.nvim",
        opts = function(_, opts)
            opts.options.refresh = { refresh_time = 80, statusline = 2000 }
            table.insert(opts.sections.lualine_c, {
                function()
                    local project = package.loaded["config.cpp_project"]
                    return project and project.status() or ""
                end,
                cond = function() return vim.o.columns >= 110 end,
            })
        end,
    },
    {
        "stevearc/conform.nvim",
        opts = { formatters_by_ft = {
            python = { "ruff_format" }, cmake = { "cmake_format" },
            c = { "clang_format" }, cpp = { "clang_format" },
        } },
    },
    -- disable plugins
    { "folke/tokyonight.nvim", enabled = false },
    { "folke/flash.nvim", enabled = false },
    { "echasnovski/mini.ai", enabled = false },
    { "williamboman/mason.nvim", enabled = false },
    { "williamboman/mason-lspconfig.nvim", enabled = false },
    { "stevearc/dressing.nvim", enabled = false },
    { "Bilal2453/luvit-meta", enabled = false },
    { "mfussenegger/nvim-lint", enabled = false },
    { "nvimdev/dashboard-nvim", enabled = false },
    { "windwp/nvim-ts-autotag", enabled = false },
    { "echasnovski/mini.icons", enabled = false },
    { "nvim-treesitter/nvim-treesitter-textobjects", enabled = false },
    { "nvim-treesitter/nvim-treesitter", enabled = false },
    { "folke/ts-comments.nvim", enabled = false },
    {
        "kevinhwang91/nvim-ufo",
        event = "LazyFile",
        dependencies = "kevinhwang91/promise-async",
        opts = {
            provider_selector = function(_, filetype, buftype)
                if filetype == "bigfile" or buftype ~= "" then return "" end
                return { "lsp", "indent" }
            end,
        },
    },
    {
        "ibhagwan/fzf-lua",
        keys = { { "<leader><space>", ":", desc = "Switch Command mode" } },
        config = function()
            local opts = require("config.search").options(false)
            require("fzf-lua").setup({ "telescope", files = opts.files, grep = opts.grep })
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
    -- Replace LazyVim's VeryLazy events. Keep pairs in both input modes.
    { "echasnovski/mini.pairs", event = function() return { "InsertEnter", "CmdlineEnter" } end },
    {
        "akinsho/bufferline.nvim",
        event = function() return { "LazyFile", "BufAdd", "SessionLoadPost" } end,
        cmd = { "BufferLineCyclePrev", "BufferLineCycleNext" },
    },
    { "folke/which-key.nvim", event = "VeryLazy", opts = { preset = "classic" } },
    {
        "saghen/blink.cmp",
        opts = {
            keymap = {
                ["<CR>"] = { "accept", "fallback" },
                ["<Tab>"] = { "select_next", "snippet_forward", "fallback" },
                ["<S-Tab>"] = { "select_prev", "snippet_backward", "fallback" },
            },
        },
    },
}
