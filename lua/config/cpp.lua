-- C/C++ buffer-local navigation using the connected clangd.
local M = {}
local api = vim.api

local function switch_header()
    local buf = api.nvim_get_current_buf()
    local client = vim.lsp.get_clients({ name = "clangd", bufnr = buf })[1]
    if not client then return vim.notify("clangd 尚未连接", vim.log.levels.WARN) end
    client:request("textDocument/switchSourceHeader", { uri = vim.uri_from_bufnr(buf) }, function(err, uri)
        if api.nvim_get_current_buf() ~= buf then return end
        if err or not uri or uri == "" then return vim.notify("未找到对应的头文件或实现文件") end
        vim.cmd.edit(vim.fn.fnameescape(vim.uri_to_fname(uri)))
    end, buf)
end

-- Use the semantic tokens already published by clangd. Restrict the scan to
-- the selected definition, including calls with multi-line template arguments.
local function calls(range)
    local buf = api.nvim_get_current_buf()
    local lines = api.nvim_buf_get_text(buf, range[1], range[2], range[3], range[4], {})
    local source, base, items = table.concat(lines, "\n"), 0, {}
    for i, line in ipairs(lines) do
        local row = range[1] + i - 1
        for start, name, after in line:gmatch("()([%a_][%w_]*)()") do
            if source:find("^%s*%(", base + after) or source:find("^%s*%b<>%s*%(", base + after) then
                local col = start - 1 + (i == 1 and range[2] or 0)
                for _, token in ipairs(vim.lsp.semantic_tokens.get_at_pos(buf, row, col) or {}) do
                    if (token.type == "function" or token.type == "method") and not token.modifiers.declaration then
                        items[#items + 1] = { bufnr = buf, lnum = row + 1, col = col + 1, text = name }
                        break
                    end
                end
            end
        end
        base = base + #line + 1
    end
    if #items == 0 then return vim.notify("未找到直接调用，请确认 clangd 语义高亮已就绪") end
    vim.fn.setloclist(0, {}, " ", { title = "当前函数的调用位置", items = items })
    vim.cmd("botright lopen")
end

local function jump(forward, last)
    local row, count = vim.fn.line("."), vim.v.count1
    require("config.cpp_symbols").with_index(function(data)
        local items = data.functions
        local i, step = forward and 1 or #items, forward and 1 or -1
        while items[i] do
            local line = items[i][last and 3 or 1] + 1
            if (line - row) * step > 0 then
                count = count - 1
                if count == 0 then
                    vim.cmd("normal! m'")
                    api.nvim_win_set_cursor(0, { line, 0 })
                    vim.cmd("normal! ^zv")
                    return
                end
            end
            i = i + step
        end
    end)
end

local function select_object(fn, inner)
    require("config.cpp_symbols").enclosing(fn, function(r)
        local sr, sc, er, ec = unpack(r)
        if vim.fn.mode():match("[vV\22]") then vim.cmd("normal! " .. vim.keycode("<Esc>")) end
        if inner then
            api.nvim_win_set_cursor(0, { er + 1, ec - 1 })
            return vim.cmd("normal! vi{")
        end
        api.nvim_win_set_cursor(0, { sr + 1, sc })
        vim.cmd("normal! v")
        api.nvim_win_set_cursor(0, { er + 1, ec - 1 })
    end, true)
end

local function navigation(map)
    for _, key in ipairs({ "[m", "]m", "[M", "]M" }) do
        map("n", key, function() jump(key:sub(1, 1) == "]", key:sub(2) == "M") end, "跳转到函数边界")
    end
    for _, key in ipairs({ "af", "if", "ac", "ic" }) do
        map({ "x", "o" }, key, function()
            select_object(key:sub(2) == "f", key:sub(1, 1) == "i")
        end, "选择函数或类型")
    end
end

function M.setup()
    api.nvim_create_autocmd("FileType", {
        group = api.nvim_create_augroup("CppNavigation", { clear = true }),
        pattern = { "c", "cpp" },
        callback = function(event)
            local buf = event.buf
            -- nvim-ufo supplies folds from clangd, with indentation as fallback.
            if not vim.wo.diff then
                vim.opt_local.foldmethod = "manual"
                vim.opt_local.foldexpr = "0"
            end
            vim.bo[buf].synmaxcol = 320
            if event.match == "cpp" then
                vim.b[buf].autoformat = false
                vim.bo[buf].commentstring = "// %s"
            end
            local function map(mode, key, action, desc)
                vim.keymap.set(mode, key, action, { buffer = buf, desc = "C++ · " .. desc })
            end
            -- Preserve the shorter command names used by the previous LSP launcher.
            api.nvim_buf_create_user_command(buf, "ClangdSwitchSourceHeader", switch_header, {})
            api.nvim_buf_create_user_command(buf, "ClangdShowSymbolInfo", "LspClangdShowSymbolInfo", {})
            map("n", "<leader>ch", switch_header, "头文件 / 实现文件")
            map("n", "<leader>cI", vim.lsp.buf.incoming_calls, "调用者")
            map("n", "<leader>cO", function() require("config.cpp_symbols").enclosing(true, calls) end, "函数内的调用位置")
            map("n", "<leader>cH", function()
                local hint = vim.lsp.inlay_hint
                hint.enable(not hint.is_enabled({ bufnr = buf }), { bufnr = buf })
            end, "切换类型与参数提示")
            navigation(map)
        end,
    })
end

return M
