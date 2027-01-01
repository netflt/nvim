local clang_filetypes = { "c", "cpp", "objc", "objcpp", "cuda", "proto" }
local optional = {
    lua_ls = { "lua-language-server", { "lua" } },
    pyright = { "pyright-langserver", { "python" } },
    bashls = { "bash-language-server", { "sh", "bash" } },
    cmake = { "cmake-language-server", { "cmake" } },
    jsonls = { "vscode-json-language-server", { "json", "jsonc" } },
    vls = { "v", { "v", "vlang" } },
    yamlls = { "yaml-language-server", { "yaml", "yaml.docker-compose", "yaml.gitlab", "yaml.helm-values" } },
    ts_ls = {
        "typescript-language-server",
        {
            "javascript",
            "javascriptreact",
            "javascript.jsx",
            "typescript",
            "typescriptreact",
            "typescript.tsx",
        },
    },
}

local clangd = {
    filetypes = clang_filetypes,
    root_dir = function(buf, on_dir)
        if vim.fn.executable("clangd") == 0 then
            vim.notify_once("clangd not found. C++ editing remains available without LSP.", vim.log.levels.WARN)
            return
        end
        local root = require("ide.project.workspace").language_root(buf)
        if root then on_dir(root) end
    end,
    capabilities = { offsetEncoding = { "utf-8" } },
    flags = { debounce_text_changes = 200 },
    cmd = {
        "clangd",
        "-j=3",
        "--log=error",
        "--background-index",
        "--background-index-priority=background",
        "--clang-tidy",
        "--header-insertion=never",
        "--completion-style=detailed",
        "--function-arg-placeholders",
        "--fallback-style=llvm",
    },
    init_options = { usePlaceholders = true, completeUnimported = true, clangdFileStatus = false },
}

-- A --compile-commands-dir flag is valid for one workspace only.
-- Native LSP reuses clangd within a root and separates unrelated roots.
local function setup_clangd(name, config)
    local base = config.cmd
    config.ide_clangd = true
    local server = require("ide.cpp.clangd")
    config.on_exit = server.on_exit
    config.handlers = config.handlers or {}
    config.handlers["textDocument/publishDiagnostics"] = server.publish_diagnostics
    config.cmd = function(dispatchers, client)
        local root = client.root_dir
        local cmd, db = require("ide.project.workspace").command(base, root)
        client.ide_database = db
        client.ide_revision = server.revision(db)
        return vim.lsp.rpc.start(cmd, dispatchers, {
            cwd = root and vim.uv.fs_realpath(root),
            env = client.cmd_env,
            detached = client.detached,
        })
    end
    vim.lsp.config(name, config)
    vim.lsp.enable(name)
    return true
end

-- Load each optional server's native config only for a matching file.
-- Avoid parsing six unrelated server configs when starting clangd.
local function register(name, config)
    local types = optional[name][2]
    local function enable()
        vim.lsp.config(name, config)
        vim.lsp.enable(name)
    end
    if vim.tbl_contains(types, vim.bo.filetype) then
        enable()
    else
        vim.api.nvim_create_autocmd("FileType", { pattern = types, once = true, callback = enable })
    end
    return true
end

local function setup_diagnostics(opts)
    opts.inlay_hints.enabled = false
    opts.diagnostics = {
        underline = { severity = vim.diagnostic.severity.ERROR },
        signs = true,
        severity_sort = true,
        update_in_insert = false,
        virtual_text = false,
    }
    opts.capabilities = vim.tbl_deep_extend("force", opts.capabilities or {}, {
        textDocument = { foldingRange = { dynamicRegistration = false, lineFoldingOnly = true } },
    })

    -- On Neovim 0.11 some servers request a pull-diagnostic refresh
    -- without a corresponding built-in client handler.
    local refresh = "workspace/diagnostic/refresh"
    if not vim.lsp.handlers[refresh] then
        vim.lsp.handlers[refresh] = function(_, _, ctx)
            local client = vim.lsp.get_client_by_id(ctx.client_id)
            if client then
                for buf in pairs(client.attached_buffers) do
                    if vim.fn.bufwinid(buf) >= 0 and client:supports_method("textDocument/diagnostic", buf) then
                        client:request("textDocument/diagnostic", {
                            textDocument = vim.lsp.util.make_text_document_params(buf),
                        }, vim.lsp.diagnostic.on_diagnostic, buf)
                    end
                end
            end
            return vim.NIL
        end
    end
end

return {
    "neovim/nvim-lspconfig",
    -- Override LazyFile. Reading a log or Markdown file needs no language server.
    event = function() return {} end,
    ft = function(_, filetypes)
        vim.list_extend(filetypes, clang_filetypes)
        for _, spec in pairs(optional) do
            if vim.fn.executable(spec[1]) == 1 then vim.list_extend(filetypes, spec[2]) end
        end
        return filetypes
    end,
    cmd = { "LspInfo", "LspLog", "LspStart", "LspStop", "LspRestart" },
    opts = function(_, opts)
        setup_diagnostics(opts)
        opts.servers.clangd = clangd
        opts.setup.clangd = setup_clangd

        for server, spec in pairs(optional) do
            opts.servers[server] = opts.servers[server] or {}
            opts.servers[server].enabled = vim.fn.executable(spec[1]) == 1
            opts.setup[server] = register
        end
        -- No indexing of unopened Python files or implicit CMake generation on read.
        opts.servers.pyright.settings =
            { python = { analysis = { diagnosticMode = "openFilesOnly", indexing = false } } }
        opts.servers.cmake.init_options = { buildDirectory = vim.fn.stdpath("cache") .. "/cmake-docs" }
        opts.servers.jsonls.root_dir = function(buf, on_dir)
            local file = vim.api.nvim_buf_get_name(buf)
            if file ~= "" and vim.fn.getfsize(file) <= 256 * 1024 then
                on_dir(vim.fs.root(file, { ".git", "package.json" }) or vim.fs.dirname(file))
            end
        end
        opts.servers.jsonls.settings = { json = { schemaDownload = { enable = false } } }
        opts.servers.yamlls.settings = { yaml = { schemaStore = { enable = false } } }
        opts.servers.pyright.capabilities = { offsetEncoding = { "utf-8" } }
    end,
}
