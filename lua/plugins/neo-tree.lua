return {
    "nvim-neo-tree/neo-tree.nvim",
    opts = function(_, opts)
        local search = require("config.search")
        opts.filesystem = vim.tbl_deep_extend("force", opts.filesystem or {}, {
            async_directory_scan = "always",
            scan_mode = "shallow",
            use_libuv_file_watcher = false,
            filtered_items = {
                visible = false,
                show_hidden_count = false,
                hide_dotfiles = false,
                hide_gitignored = true,
                hide_by_name = vim.deepcopy(search.dir_names),
                hide_by_pattern = vim.deepcopy(search.dir_globs),
                never_show = { ".git" },
            },
        })
    end,
}
