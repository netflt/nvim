return {
    { "folke/todo-comments.nvim", opts = { highlight = { exclude = { "bigfile" } } } },
    {
        "stevearc/conform.nvim",
        opts = {
            formatters_by_ft = {
                python = { "ruff_format" },
                cmake = { "cmake_format" },
                c = { "clang_format" },
                cpp = { "clang_format" },
            },
        },
    },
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
        keys = { { "<leader><space>", ":", desc = "Enter command-line mode" } },
        config = function()
            local opts = require("editor.search").options(false)
            require("fzf-lua").setup({ "telescope", files = opts.files, grep = opts.grep })
        end,
    },
    -- Replace LazyVim's VeryLazy events. Keep pairs in both input modes.
    { "echasnovski/mini.pairs", event = function() return { "InsertEnter", "CmdlineEnter" } end },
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
