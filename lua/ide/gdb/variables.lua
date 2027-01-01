-- The console keeps its own print settings. Ask GDB to delimit fields and
-- array elements so commas and equals signs inside strings stay untouched.
local M = {}
local api = vim.api
local ns = api.nvim_create_namespace("cpp-gdb-variables")

function M.query(command, action)
    local pretty = "with width 0 -- with print pretty on -- with print array on -- with print array-indexes on -- "
    -- Bound the work inside GDB, before its UDP reply. 'output' also avoids
    -- retaining a new copy in GDB's value history on every single step.
    local elements = command == "info locals" and 24 or 32
    local query = tostring(command):gsub("^print ", "output ")
    if action then query = "nvim-gdb-variables " .. action .. " " .. query end
    return pretty .. "with print elements " .. elements .. " -- with print max-depth 2 -- " .. query
end

local function display(text)
    if not text:find("[^ -~]") then return #text end
    return vim.fn.strdisplaywidth(text)
end

function M.status(panel, message)
    if not api.nvim_win_is_valid(panel.win) or api.nvim_win_get_buf(panel.win) ~= panel.buf then return end
    local bar = " GDB · Variables %= " .. (message or "Enter to toggle") .. "  "
    if vim.wo[panel.win].winbar ~= bar then vim.wo[panel.win].winbar = bar end
end

-- Only shorten summaries emitted by the STL printers. A quoted value, an
-- error message or an unfamiliar printer's output stays in the value cell.
local function summarize(row)
    local value = row.value
    if value:sub(1, 5) == "std::" then
        -- At the print depth limit GDB appends " = {...}" to the summary.
        local summary = value:gsub(" = {%.%.%.}$", "")
        local kind = summary:match("^std::(vector) of length %-?%d+, capacity %-?%d+$")
            or summary:match("^std::([%w_]+) with %d+ elements?$")
        if kind then
            row.value = kind
            row.hl = summary:find(" %-") and "DiagnosticWarn" or "Type"
            return
        end
    end
    if
        value:match("^std::vector of length %-")
        or value:find("<error")
        or value:match("^No symbol")
        or value:match("^Cannot access")
        or value:match("^Unable to")
        or value:match("^Query ")
        or value:match("^Pointer expired")
    then
        row.hl = "DiagnosticWarn"
    elseif value:match("^%-?%d") then
        row.hl = "Number"
    elseif value:match('^"') then
        row.hl = "String"
    elseif value == "true" or value == "false" then
        row.hl = "Boolean"
    end
end

local function add_result(rows, section, result)
    local groups = { section }
    local expr = result.command:match("^print (.+)$")
    local text = vim.trim(result.value or "")
    if text == "" then text = "Value unavailable" end
    for i, line in ipairs(vim.split(text, "\n", { plain = true })) do
        local body = vim.trim(line)
        if #groups > 1 and body:match("^},?$") then
            groups[#groups] = nil
        elseif body ~= "" then
            local name, value
            if expr and i == 1 then
                name, value = expr, body
            elseif body:sub(1, 1) == "[" then
                name, value = body:match("^(%b[]) = (.*)$")
            else
                name, value = body:match("^([^\"']-) = (.*)$")
            end
            value = value or body
            if #groups > 1 then value = value:gsub(",$", "") end
            local handle, address = value:match("^@ptr(%d+)@(.*)$")
            if handle then value = address end
            -- Map keys can contain a pointer inside the index, not a value row.
            if name then name = name:gsub("^%[@ptr%d+@", "[") end
            local branch = value:sub(-1) == "{"
            if branch then value = value == "{" and "{…}" or value:gsub(" = {$", "") end
            local key = groups[#groups] .. "\t" .. (name or body)
            local row = { name = name or "", value = value, depth = #groups - 1, key = key, branch = branch }
            row.pointer = tonumber(handle)
            summarize(row)
            rows[#rows + 1] = row
            if branch then groups[#groups + 1] = key end
        end
    end
end

local function parse(results)
    local rows, locals, watches = {}, {}, {}
    for _, result in ipairs(results) do
        table.insert(result.command == "info locals" and locals or watches, result)
    end
    local function section(title, entries)
        if #entries == 0 then return end
        rows[#rows + 1] = { title = title }
        for _, entry in ipairs(entries) do
            add_result(rows, title, entry)
        end
    end
    section("Watches", watches)
    section("Locals", locals)
    return rows
end

-- Wrap by screen cells, keeping combining marks with their base character.
local function wrap(text, width)
    if display(text) <= width then return { text } end
    local lines, part, used = {}, {}, 0
    for _, char in ipairs(vim.fn.split(text, [[\zs]])) do
        local n = display(char)
        if used + n > width and used > 0 then
            lines[#lines + 1] = table.concat(part)
            part, used = {}, 0
        end
        part[#part + 1], used = char, used + n
    end
    lines[#lines + 1] = table.concat(part)
    return lines
end

local function grid(items, width)
    if #items == 0 then return { { text = "Waiting for the program to stop…", hl = "Comment" } } end
    -- Keep the divider stable as variables enter or leave scope.
    local room = math.max(8, width - 3)
    local left = math.min(42, math.floor(room * 0.54))
    local right = room - left
    local rows = {}
    local function line(name, value)
        local prefix = name .. (" "):rep(math.max(0, left - display(name))) .. " │"
        return { text = value == "" and prefix or prefix .. " " .. value, offset = #prefix + 1 }
    end
    for _, item in ipairs(items) do
        if item.title then
            if #rows > 0 then rows[#rows + 1] = { text = "" } end
            local header = line(item.title, "Value")
            header.hl = "Title"
            rows[#rows + 1] = header
            local rule = ("─"):rep(left + 1) .. "┼" .. ("─"):rep(right + 1)
            rows[#rows + 1] = { text = rule, hl = "Comment" }
        else
            local indent = (" "):rep(math.min(item.depth * (left < 23 and 1 or 2), left - 4))
            local names = wrap(item.name, left - #indent - 2)
            local values = wrap(item.value, right)
            for i = 1, math.max(#names, #values) do
                local first = i == 1
                local icon = first and (item.branch and "▾ " or item.pointer and "▸ ") or "  "
                local name = names[i] and indent .. icon .. names[i] or ""
                local row = line(name, values[i] or "")
                row.item = item
                row.key, row.name, row.value, row.value_hl = item.key, name, values[i], item.hl
                row.level = item.depth + (item.branch and 1 or 0)
                if first and item.branch then
                    row.path = item.key
                    row.level = ">" .. row.level
                end
                rows[#rows + 1] = row
            end
        end
    end
    return rows
end

-- Line numbers change when a local goes out of scope or a vector grows.
-- Carry the user's fold choices across steps by field path instead.
local function replace(panel, rows, first, old_last, last)
    local buf, win = panel.buf, panel.win
    local view = vim.fn.winsaveview()
    local selected = panel.keys and panel.keys[view.lnum]
    local closed = panel.closed or {}
    for i, path in pairs(panel.paths or {}) do
        local first = vim.fn.foldclosed(i)
        if first == i or first == -1 then closed[path] = first == i end
    end
    panel.closed, panel.paths, panel.keys = closed, {}, {}
    local lines, folds = {}, {}
    for i, row in ipairs(rows) do
        folds[i] = row.level or 0
    end
    for i = first, last do
        lines[#lines + 1] = rows[i].text
    end
    vim.b[buf].gdb_folds = folds
    if old_last >= first then api.nvim_buf_clear_namespace(buf, ns, first - 1, old_last) end
    vim.bo[buf].modifiable = true
    api.nvim_buf_set_lines(buf, first - 1, old_last, false, lines)
    vim.bo[buf].modifiable = false
    vim.cmd("normal! zX")
    for i, row in ipairs(rows) do
        panel.keys[i] = row.key
        if selected and row.key == selected then
            view.topline = math.max(1, view.topline + i - view.lnum)
            view.lnum, selected = i, nil
        end
        if row.path then
            panel.paths[i] = row.path
            local state = closed[row.path]
            if state ~= nil then
                local first = vim.fn.foldclosed(i)
                if (first == i and not state) or (first == -1 and state) then
                    api.nvim_win_set_cursor(win, { i, 0 })
                    vim.cmd("normal! za")
                end
            end
        end
    end
    vim.fn.winrestview(view)
end

local function unchanged(a, b)
    return a
        and b
        and a.text == b.text
        and a.key == b.key
        and a.level == b.level
        and a.hl == b.hl
        and a.value_hl == b.value_hl
end

local function draw(panel)
    local buf, win = panel.buf, panel.win
    if not api.nvim_win_is_valid(win) or api.nvim_win_get_buf(win) ~= buf then return end
    panel.width = api.nvim_win_get_width(win)
    local rows = grid(panel.items, panel.width)
    -- Preserve the unchanged prefix and suffix, including their highlights.
    local old = panel.rows or {}
    local first, last, old_last = 1, #rows, #old
    while unchanged(old[first], rows[first]) do
        first = first + 1
    end
    -- The same address can have a new handle after a step.
    if first > last and first > old_last then
        panel.rows = rows
        return
    end
    while last >= first and old_last >= first and unchanged(old[old_last], rows[last]) do
        old_last, last = old_last - 1, last - 1
    end
    if not panel.rows then old_last = api.nvim_buf_line_count(buf) end
    api.nvim_win_call(win, function() replace(panel, rows, first, old_last, last) end)
    panel.rows = rows
    for i = first, last do
        local row = rows[i]
        local function mark(hl, start, finish)
            api.nvim_buf_set_extmark(buf, ns, i - 1, start, { end_col = finish, hl_group = hl })
        end
        if row.hl then mark(row.hl, 0, #row.text) end
        if row.name and row.name ~= "" then
            mark(row.name:match("%[%d+%]$") and "Comment" or "Identifier", 0, #row.name)
        end
        if row.value_hl and row.value and row.value ~= "" then
            mark(row.value_hl, row.offset, row.offset + #row.value)
        end
    end
end

function M.expand(panel, item, value)
    local index
    for i, current in ipairs(panel.items) do
        if current == item then
            index = i
            break
        end
    end
    if not index or item.branch then return end
    local children = {}
    -- Flatten the outer braces of a struct. Scalars need their own value row.
    add_result(children, item.key, { command = "print *", value = value })
    local object = children[1].branch and #children > 1
    if object then table.remove(children, 1) end
    for i, child in ipairs(children) do
        child.depth = child.depth + item.depth + (object and 0 or 1)
        table.insert(panel.items, index + i, child)
    end
    item.branch = true
    panel.closed[item.key] = false
    draw(panel)
end

function M.render(panel, results)
    M.status(panel)
    if not panel.changed and panel.results and vim.deep_equal(results, panel.results) then return end
    panel.changed = false
    panel.results = results
    local before = panel.values or {}
    panel.items, panel.values = parse(results), {}
    for _, item in ipairs(panel.items) do
        if item.key and item.name ~= "" then
            local old = before[item.key]
            if old and old ~= item.value and item.hl ~= "DiagnosticWarn" then
                item.hl, panel.changed = "DiffText", true
            end
            panel.values[item.key] = item.value
        end
    end
    draw(panel)
end

function M.foldtext() return (vim.fn.getline(vim.v.foldstart):gsub("▾", "▸", 1)) end

function M.open(buf, source, console)
    -- Split the console when both bottom panes fit. Leave the source and sidebar intact.
    local min_width = 110
    local anchor = source and api.nvim_win_is_valid(source) and source or api.nvim_get_current_win()
    if
        vim.g.gdb_variables_anchor ~= "source"
        and console
        and api.nvim_win_is_valid(console)
        and api.nvim_win_get_tabpage(console) == api.nvim_get_current_tabpage()
        and api.nvim_win_get_config(console).relative == ""
        and api.nvim_win_get_width(console) >= min_width
    then
        anchor = console
    end
    local width = api.nvim_win_get_width(anchor)
    local vertical = width >= min_width
    local win = api.nvim_open_win(buf, false, {
        win = anchor,
        split = vertical and "right" or "below",
        width = vertical and math.floor(width * 0.32) or nil,
    })
    if anchor == console and vertical then
        -- Let the source absorb terminal resizes instead of collapsing the bottom row.
        vim.wo[win].winfixwidth, vim.wo[win].winfixheight = true, true
    end
    return win
end

function M.setup(panel)
    local buf, win = panel.buf, panel.win
    local wo = vim.wo[win]
    -- This scratch buffer has its own folds, independent of clangd and indentation.
    local ufo = package.loaded.ufo
    if ufo and ufo.hasAttached(buf) then ufo.detach(buf) end
    vim.b[buf].snacks_scroll = false
    vim.b[buf].snacks_indent = false
    vim.b[buf].gdb_folds = {}
    wo.number, wo.relativenumber, wo.list = false, false, false
    wo.signcolumn, wo.foldcolumn, wo.wrap, wo.sidescrolloff = "no", "0", false, 0
    M.status(panel)
    wo.foldexpr = "get(b:gdb_folds, v:lnum - 1, 0)"
    wo.foldtext = "v:lua.require'ide.gdb.variables'.foldtext()"
    wo.foldmethod, wo.foldlevel, wo.foldenable = "expr", 0, true
    api.nvim_win_call(win, function() vim.opt_local.fillchars:append({ fold = " ", eob = " " }) end)
    vim.keymap.set("n", "<CR>", function()
        local row = panel.rows and panel.rows[vim.fn.line(".")]
        local item = row and row.item
        if item and item.pointer and not item.branch then
            panel.expand(item)
        elseif vim.fn.foldlevel(".") > 0 then
            vim.cmd("normal! za")
        end
    end, { buffer = buf, desc = "GDB · Expand or collapse variable" })

    -- A layout change must never evaluate a watch expression again.
    local resize = api.nvim_create_autocmd("WinResized", {
        callback = function()
            -- Debugger cleanup can close the split inside a non-nested autocommand.
            if not api.nvim_win_is_valid(win) or api.nvim_win_get_buf(win) ~= buf then return true end
            if not panel.items or panel.resizing or api.nvim_win_get_width(win) == panel.width then return end
            panel.resizing = true
            vim.defer_fn(function()
                panel.resizing = false
                if api.nvim_win_is_valid(win) and api.nvim_win_get_width(win) ~= panel.width then draw(panel) end
            end, 32)
        end,
    })
    api.nvim_create_autocmd("BufWipeout", {
        buffer = buf,
        once = true,
        callback = function() api.nvim_del_autocmd(resize) end,
    })
end

return M
