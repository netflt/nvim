" Compile only the stock Markdown highlighting with the backtracking engine.
" Searches and all other filetypes keep the user's chosen engine.
if exists('b:current_syntax') || &l:filetype !=# 'markdown' || &regexpengine != 0
    finish
endif
let s:saved_engine = &regexpengine
try
    set regexpengine=1
    execute 'source ' . fnameescape($VIMRUNTIME . '/syntax/markdown.vim')
finally
    let &regexpengine = s:saved_engine
    unlet s:saved_engine
endtry
