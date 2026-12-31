" Override the stock syntax only in standalone c buffers.
if &l:filetype ==# 'c'
    runtime syntax/cpp_fast.vim
endif
