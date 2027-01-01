-- Share colors between cpp_fast and clangd so identifiers stay quiet as
-- semantic tokens arrive. Keep the theme's diagnostic, search and diff colors.
local keyword = "#90c4f4"
local typename = "#87cec1"
local literal = "#e7c68f"

return {
    specs = {
        terafox = {
            syntax = {
                keyword = keyword,
                conditional = keyword,
                statement = keyword,
                preproc = keyword,
                type = typename,
                builtin1 = typename,
                builtin3 = typename,
                string = literal,
                number = literal,
                const = literal,
                builtin2 = literal,
                regex = literal,
                ident = "fg1",
                variable = "fg1",
                field = "fg1",
                func = "fg1",
                builtin0 = "fg1",
                comment = "#93a9ae",
            },
        },
    },
    groups = {
        terafox = {
            ["@lsp.type.parameter"] = { link = "Identifier" },
            ["@lsp.type.namespace"] = { link = "Identifier" },
            -- Nightfox also uses syntax.func for titles and special characters.
            -- Color only functions, including clangd's standard library calls.
            Function = { fg = "#d4b5f4" },
            ["@function.method"] = { link = "Function" },
            ["@lsp.typemod.function.defaultLibrary"] = { link = "Function" },
            ["@lsp.typemod.method.defaultLibrary"] = { link = "Function" },
            ["@lsp.typemod.function.definition"] = { style = "bold" },
            ["@lsp.typemod.method.definition"] = { style = "bold" },
            CursorLine = { bg = "#1d3337" },
            CursorLineNr = { fg = "fg1" },
            Whitespace = { fg = "#203639" },
        },
    },
}
