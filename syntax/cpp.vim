" Override the stock syntax only in standalone cpp buffers.
if &l:filetype ==# 'cpp'
    runtime syntax/cpp_fast.vim
endif
